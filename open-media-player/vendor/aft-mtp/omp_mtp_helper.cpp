/*
 * Open Media Player — Native macOS Android/MTP Helper
 * Powered by android-file-transfer-linux (LGPL-2.1) Darwin IOKit USB backend.
 *
 * Commands:
 *   omp-mtp-helper --version
 *   omp-mtp-helper devices
 *   omp-mtp-helper list <filter> <storageId> <parentId>
 *   omp-mtp-helper get <filter> <objectId> <destPath>
 *   omp-mtp-helper thumb <filter> <objectId> <destPath>
 *   omp-mtp-helper serve   (persistent line-based JSON IPC + localhost HTTP/1.1 Range streaming server)
 */

#include <mtp/log.h>
#include <mtp/ptp/Device.h>
#include <mtp/ptp/IObjectStream.h>
#include <mtp/ptp/Messages.h>
#include <mtp/ptp/ObjectFormat.h>
#include <mtp/ptp/ObjectProperty.h>
#include <mtp/ptp/Session.h>
#include <mtp/usb/DeviceBusyException.h>
#include <mtp/version.h>
#include <usb/Context.h>
#include <usb/DeviceDescriptor.h>

#include <arpa/inet.h>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <strings.h>
#include <fcntl.h>
#include <iomanip>
#include <iostream>
#include <memory>
#include <mutex>
#include <netinet/in.h>
#include <random>
#include <sstream>
#include <string>
#include <sys/socket.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace {

// Produce strictly valid RFC-8259 UTF-8 JSON string (rejects overlongs and UTF-16 surrogates).
std::string jsonEscape(const std::string &input) {
    std::string out;
    out.reserve(input.size() + 8);
    out.push_back('"');
    const size_t n = input.size();
    size_t i = 0;
    while (i < n) {
        unsigned char c = static_cast<unsigned char>(input[i]);
        if (c < 0x80) {
            switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned int>(c));
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
                break;
            }
            ++i;
        } else if (c >= 0xC2 && c <= 0xDF && i + 1 < n) {
            unsigned char b1 = static_cast<unsigned char>(input[i + 1]);
            if ((b1 & 0xC0) == 0x80) {
                out.append(input, i, 2);
                i += 2;
            } else {
                out.push_back('?');
                ++i;
            }
        } else if (c >= 0xE0 && c <= 0xEF && i + 2 < n) {
            unsigned char b1 = static_cast<unsigned char>(input[i + 1]);
            unsigned char b2 = static_cast<unsigned char>(input[i + 2]);
            bool valid = ((b1 & 0xC0) == 0x80) && ((b2 & 0xC0) == 0x80) &&
                         !(c == 0xE0 && b1 < 0xA0) && // overlong
                         !(c == 0xED && b1 >= 0xA0);  // UTF-16 surrogate U+D800..U+DFFF
            if (valid) {
                out.append(input, i, 3);
                i += 3;
            } else {
                out.push_back('?');
                ++i;
            }
        } else if (c >= 0xF0 && c <= 0xF4 && i + 3 < n) {
            unsigned char b1 = static_cast<unsigned char>(input[i + 1]);
            unsigned char b2 = static_cast<unsigned char>(input[i + 2]);
            unsigned char b3 = static_cast<unsigned char>(input[i + 3]);
            bool valid = ((b1 & 0xC0) == 0x80) && ((b2 & 0xC0) == 0x80) && ((b3 & 0xC0) == 0x80) &&
                         !(c == 0xF0 && b1 < 0x90) && // overlong
                         !(c == 0xF4 && b1 >= 0x90);  // > U+10FFFF
            if (valid) {
                out.append(input, i, 4);
                i += 4;
            } else {
                out.push_back('?');
                ++i;
            }
        } else {
            out.push_back('?');
            ++i;
        }
    }
    out.push_back('"');
    return out;
}

std::string hex4(mtp::u16 value) {
    char buf[8];
    std::snprintf(buf, sizeof(buf), "%04x", static_cast<unsigned int>(value));
    return std::string(buf);
}

std::string randomHexToken() {
    std::random_device rd;
    std::mt19937_64 gen(rd());
    std::uniform_int_distribution<uint64_t> dis;
    char buf[40];
    std::snprintf(buf, sizeof(buf), "%016llx%016llx",
                  static_cast<unsigned long long>(dis(gen)),
                  static_cast<unsigned long long>(dis(gen)));
    return std::string(buf);
}

std::string trimString(const std::string &s) {
    size_t start = 0;
    while (start < s.size() && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' || s[start] == '\n' || s[start] == '\0')) {
        ++start;
    }
    size_t end = s.size();
    while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\r' || s[end - 1] == '\n' || s[end - 1] == '\0')) {
        --end;
    }
    return s.substr(start, end - start);
}

std::string lowerExt(const std::string &path) {
    size_t dot = path.rfind('.');
    if (dot == std::string::npos || dot + 1 >= path.size()) return "";
    std::string ext = path.substr(dot + 1);
    for (char &ch : ext) {
        if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
    }
    return ext;
}

std::string mimeForPath(const std::string &path) {
    std::string ext = lowerExt(path);
    if (ext == "mp4" || ext == "m4v") return "video/mp4";
    if (ext == "mov") return "video/quicktime";
    if (ext == "mkv") return "video/x-matroska";
    if (ext == "webm") return "video/webm";
    if (ext == "avi") return "video/x-msvideo";
    if (ext == "ts" || ext == "m2ts") return "video/mp2t";
    if (ext == "3gp") return "video/3gpp";
    if (ext == "mp3") return "audio/mpeg";
    if (ext == "m4a" || ext == "aac") return "audio/mp4";
    if (ext == "flac") return "audio/flac";
    if (ext == "wav") return "audio/wav";
    if (ext == "ogg" || ext == "opus") return "audio/ogg";
    if (ext == "jpg" || ext == "jpeg") return "image/jpeg";
    if (ext == "png") return "image/png";
    if (ext == "webp") return "image/webp";
    if (ext == "heic" || ext == "heif") return "image/heic";
    if (ext == "gif") return "image/gif";
    if (ext == "bmp") return "image/bmp";
    return "application/octet-stream";
}

bool sendAll(int fd, const void *buf, size_t len) {
    const uint8_t *p = static_cast<const uint8_t *>(buf);
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = ::send(fd, p + sent, len - sent, 0);
        if (n <= 0) return false;
        sent += static_cast<size_t>(n);
    }
    return true;
}

class MemoryOutputStream final : public mtp::CancellableStream, public mtp::IObjectOutputStream {
    std::vector<uint8_t> _buf;
    size_t _limit;

public:
    explicit MemoryOutputStream(size_t limit = 24 * 1024 * 1024) : _limit(limit) {}
    const std::vector<uint8_t> &bytes() const { return _buf; }

    size_t Write(const mtp::u8 *data, size_t size) override {
        CheckCancelled();
        if (_buf.size() + size > _limit) {
            throw std::runtime_error("Object exceeds memory limit");
        }
        _buf.insert(_buf.end(), data, data + size);
        return size;
    }
};

class SocketOutputStream final : public mtp::CancellableStream, public mtp::IObjectOutputStream {
    int _fd;

public:
    explicit SocketOutputStream(int fd) : _fd(fd) {}

    size_t Write(const mtp::u8 *data, size_t size) override {
        CheckCancelled();
        if (!sendAll(_fd, data, size)) {
            throw std::runtime_error("Client disconnected");
        }
        return size;
    }
};

class FileOutputStream final : public mtp::CancellableStream, public mtp::IObjectOutputStream {
    int _fd;
    mtp::u64 _written;
    mtp::u64 _total;
    bool _emitProgress;
    std::chrono::steady_clock::time_point _lastProgress;

public:
    FileOutputStream(const std::string &path, mtp::u64 total, bool emitProgress)
        : _fd(::open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644)),
          _written(0),
          _total(total),
          _emitProgress(emitProgress),
          _lastProgress(std::chrono::steady_clock::now()) {
        if (_fd < 0) {
            throw std::runtime_error("Cannot open destination file: " + path);
        }
    }

    ~FileOutputStream() override {
        if (_fd >= 0) {
            ::close(_fd);
        }
    }

    mtp::u64 bytesWritten() const { return _written; }

    size_t Write(const mtp::u8 *data, size_t size) override {
        CheckCancelled();
        size_t offset = 0;
        while (offset < size) {
            ssize_t r = ::write(_fd, data + offset, size - offset);
            if (r < 0) {
                throw std::runtime_error("Write failed");
            }
            offset += static_cast<size_t>(r);
        }
        _written += size;
        if (_emitProgress) {
            auto now = std::chrono::steady_clock::now();
            if (now - _lastProgress >= std::chrono::milliseconds(100)) {
                _lastProgress = now;
                std::cerr << "PROGRESS " << _written << " " << _total << std::endl;
            }
        }
        return size;
    }
};

std::string resolveFriendlyName(const mtp::SessionPtr &session, const mtp::msg::DeviceInfo &info) {
    try {
        std::string friendly = trimString(session->GetDeviceStringProperty(mtp::DeviceProperty::DeviceFriendlyName));
        if (!friendly.empty()) return friendly;
    } catch (...) {
    }
    std::string model = trimString(info.Model);
    std::string mfg = trimString(info.Manufacturer);
    if (!model.empty()) {
        if (!mfg.empty() && model.find(mfg) == std::string::npos) return mfg + " " + model;
        return model;
    }
    if (!mfg.empty()) return mfg;
    return "Android Device";
}

mtp::u64 resolveObjectSize(const mtp::SessionPtr &session, mtp::ObjectId objectId, const mtp::msg::ObjectInfo &info) {
    mtp::u64 size = info.ObjectCompressedSize;
    if (size == 0xffffffffu) {
        try {
            size = session->GetObjectIntegerProperty(objectId, mtp::ObjectProperty::ObjectSize);
        } catch (...) {
        }
    }
    return size;
}

bool isKnownMobileOrCameraVendor(mtp::u16 vid) {
    switch (vid) {
    case 0x04e8: case 0x18d1: case 0x2717: case 0x22d9: case 0x2a70:
    case 0x2d95: case 0x12d1: case 0x0fce: case 0x22b8: case 0x0bb4:
    case 0x1004: case 0x0b05: case 0x17ef: case 0x19d2: case 0x2ae5:
    case 0x04a9: case 0x04b0: case 0x054c: case 0x04cb: case 0x2672:
    case 0x2ca3: case 0x091e: case 0x2833:
        return true;
    default:
        return false;
    }
}

mtp::SessionPtr openSessionWithRetry(const mtp::DevicePtr &device) {
    std::string lastErr;
    for (int attempt = 0; attempt < 3; ++attempt) {
        try {
            return device->OpenSession(1);
        } catch (const std::exception &ex) {
            lastErr = ex.what();
            mtp::error("OpenSession attempt ", attempt + 1, " failed: ", lastErr);
            std::this_thread::sleep_for(std::chrono::milliseconds(150));
        }
    }
    throw std::runtime_error(lastErr.empty() ? "OpenSession failed" : lastErr);
}

std::string serializeDeviceRecord(
    const std::string &filter,
    const std::string &vidHex,
    const std::string &pidHex,
    const mtp::SessionPtr &session
) {
    const auto &info = session->GetDeviceInfo();
    std::string friendly = resolveFriendlyName(session, info);
    std::string serial = trimString(info.SerialNumber);
    std::string mfg = trimString(info.Manufacturer);
    std::string model = trimString(info.Model);
    std::string devId = filter + (serial.empty() ? "" : (":" + serial));

    std::ostringstream out;
    out << "{\"id\":" << jsonEscape(devId)
        << ",\"filter\":" << jsonEscape(filter)
        << ",\"vendorId\":" << jsonEscape(vidHex)
        << ",\"productId\":" << jsonEscape(pidHex)
        << ",\"manufacturer\":" << jsonEscape(mfg)
        << ",\"model\":" << jsonEscape(model)
        << ",\"friendlyName\":" << jsonEscape(friendly)
        << ",\"serial\":" << jsonEscape(serial)
        << ",\"storages\":[";

    bool firstStorage = true;
    try {
        auto storageIds = session->GetStorageIDs();
        for (const auto &sid : storageIds.StorageIDs) {
            try {
                auto sinfo = session->GetStorageInfo(sid);
                std::string sname = trimString(sinfo.GetName());
                if (sname.empty()) sname = "Storage " + std::to_string(sid.Id);
                if (!firstStorage) out << ",";
                firstStorage = false;
                out << "{\"id\":" << sid.Id
                    << ",\"name\":" << jsonEscape(sname)
                    << ",\"maxCapacity\":" << sinfo.MaxCapacity
                    << ",\"freeSpace\":" << sinfo.FreeSpaceInBytes
                    << ",\"storageType\":" << sinfo.StorageType
                    << "}";
            } catch (const std::exception &ex) {
                mtp::error("GetStorageInfo failed: ", ex.what());
            }
        }
    } catch (const std::exception &ex) {
        mtp::error("GetStorageIDs failed: ", ex.what());
    }
    out << "]}";
    return out.str();
}

std::string listObjectsInSession(const mtp::SessionPtr &session, mtp::u32 storageRaw, mtp::u32 parentRaw) {
    mtp::StorageId storageId = storageRaw == 0 ? mtp::Session::AllStorages : mtp::StorageId(storageRaw);
    mtp::ObjectId parentId = parentRaw == 0 ? mtp::Session::Root : mtp::ObjectId(parentRaw);

    mtp::msg::ObjectHandles handles;
    bool filterRootOnly = false;
    try {
        handles = session->GetObjectHandles(storageId, mtp::ObjectFormat::Any, parentId);
    } catch (const std::exception &ex) {
        if (parentRaw == 0) {
            mtp::error("GetObjectHandles(Root) failed (", ex.what(), "), retrying with Device(0)...");
            handles = session->GetObjectHandles(storageId, mtp::ObjectFormat::Any, mtp::Session::Device);
            filterRootOnly = true;
        } else {
            throw;
        }
    }

    std::ostringstream out;
    out << "{\"entries\":[";
    bool first = true;
    for (const auto &oid : handles.ObjectHandles) {
        try {
            auto info = session->GetObjectInfo(oid);
            if (info.Filename.empty()) continue;
            if (filterRootOnly && info.ParentObject.Id != 0 && info.ParentObject != mtp::Session::Root) {
                continue;
            }
            bool isFolder = (info.ObjectFormat == mtp::ObjectFormat::Association);
            mtp::u64 size = isFolder ? 0 : resolveObjectSize(session, oid, info);
            bool hasThumb = (!isFolder && info.ThumbCompressedSize > 0);
            if (!first) out << ",";
            first = false;
            out << "{\"id\":" << oid.Id
                << ",\"parentId\":" << info.ParentObject.Id
                << ",\"storageId\":" << info.StorageId.Id
                << ",\"name\":" << jsonEscape(info.Filename)
                << ",\"isFolder\":" << (isFolder ? "true" : "false")
                << ",\"size\":" << size
                << ",\"modified\":" << jsonEscape(info.ModificationDate.empty() ? info.CaptureDate : info.ModificationDate)
                << ",\"hasThumb\":" << (hasThumb ? "true" : "false")
                << ",\"format\":" << static_cast<unsigned int>(info.ObjectFormat)
                << "}";
        } catch (const std::exception &ex) {
            mtp::error("GetObjectInfo(", oid.Id, ") skipped: ", ex.what());
        }
    }
    out << "]}";
    return out.str();
}

std::string getObjectInSession(const mtp::SessionPtr &session, mtp::u32 objectRaw, const std::string &destPath) {
    mtp::ObjectId oid(objectRaw);
    auto info = session->GetObjectInfo(oid);
    mtp::u64 total = resolveObjectSize(session, oid, info);

    std::string partPath = destPath + ".part";
    try {
        auto stream = std::make_shared<FileOutputStream>(partPath, total, true);
        session->GetObject(oid, stream);
        mtp::u64 bytes = stream->bytesWritten();
        stream.reset();
        if (::rename(partPath.c_str(), destPath.c_str()) != 0) {
            ::unlink(partPath.c_str());
            return "{\"ok\":false,\"error\":\"Failed to finalize downloaded file\"}";
        }
        std::cerr << "PROGRESS " << bytes << " " << (total > 0 ? total : bytes) << std::endl;
        std::ostringstream out;
        out << "{\"ok\":true,\"path\":" << jsonEscape(destPath) << ",\"bytes\":" << bytes << "}";
        return out.str();
    } catch (const std::exception &ex) {
        ::unlink(partPath.c_str());
        return std::string("{\"ok\":false,\"error\":") + jsonEscape(ex.what()) + "}";
    }
}

std::string getThumbInSession(const mtp::SessionPtr &session, mtp::u32 objectRaw, const std::string &destPath) {
    mtp::ObjectId oid(objectRaw);
    std::string partPath = destPath + ".part";
    try {
        auto stream = std::make_shared<FileOutputStream>(partPath, 0, false);
        session->GetThumb(oid, stream);
        mtp::u64 bytes = stream->bytesWritten();
        stream.reset();
        if (bytes == 0) {
            ::unlink(partPath.c_str());
            return "{\"ok\":false,\"error\":\"Empty thumbnail\"}";
        }
        if (::rename(partPath.c_str(), destPath.c_str()) != 0) {
            ::unlink(partPath.c_str());
            return "{\"ok\":false,\"error\":\"Rename failed\"}";
        }
        std::ostringstream out;
        out << "{\"ok\":true,\"path\":" << jsonEscape(destPath) << ",\"bytes\":" << bytes << "}";
        return out.str();
    } catch (const std::exception &ex) {
        ::unlink(partPath.c_str());
        return std::string("{\"ok\":false,\"error\":") + jsonEscape(ex.what()) + "}";
    }
}

struct PersistentSession {
    std::mutex mu;
    std::string activeFilter;
    std::string vidHex;
    std::string pidHex;
    mtp::DevicePtr device;
    mtp::SessionPtr session;
    int httpPort = 0;
    std::string httpToken;

    void disconnectLocked() {
        session.reset();
        device.reset();
        activeFilter.clear();
        vidHex.clear();
        pidHex.clear();
    }

    bool ensureConnectedLocked(const std::string &filter, std::string &errOut) {
        if (session && (filter.empty() || filter == activeFilter)) {
            return true;
        }
        disconnectLocked();
        int wantVid = -1, wantPid = -1;
        bool hasFilter = (!filter.empty() && std::sscanf(filter.c_str(), "%x:%x", &wantVid, &wantPid) == 2);

        for (int pass = 0; pass < 3; ++pass) {
            auto ctx = std::make_shared<mtp::usb::Context>();
            for (const auto &desc : ctx->GetDevices()) {
                mtp::u16 vid = 0, pid = 0;
                try {
                    vid = desc->GetVendorId();
                    pid = desc->GetProductId();
                } catch (...) {
                    continue;
                }
                if (vid == 0x05ac) continue;
                if (hasFilter && (vid != wantVid || pid != wantPid)) continue;
                try {
                    auto dev = mtp::Device::Open(ctx, desc, /*claimInterface=*/true, /*resetDevice=*/false);
                    if (!dev) continue;
                    auto sess = openSessionWithRetry(dev);
                    device = dev;
                    session = sess;
                    vidHex = hex4(vid);
                    pidHex = hex4(pid);
                    activeFilter = vidHex + ":" + pidHex;
                    return true;
                } catch (const std::exception &ex) {
                    errOut = ex.what();
                    mtp::error("Connect pass ", pass + 1, " failed for ", hex4(vid), ":", hex4(pid), ": ", errOut);
                }
            }
            if (pass < 2) {
                std::this_thread::sleep_for(std::chrono::milliseconds(250));
            }
        }
        if (errOut.empty()) {
            errOut = "Android device not found or busy";
        }
        return false;
    }

    std::string scanDevicesJSONLocked() {
        if (session) {
            try {
                // Actively probe USB so unplugging the cable is detected immediately.
                auto ids = session->GetStorageIDs();
                (void)ids;
                std::string rec = serializeDeviceRecord(activeFilter, vidHex, pidHex, session);
                std::ostringstream out;
                out << "{\"devices\":[" << rec << "],\"busyDetected\":false,\"busyDevices\":[]"
                    << ",\"httpPort\":" << httpPort << ",\"httpToken\":" << jsonEscape(httpToken) << "}";
                return out.str();
            } catch (const std::exception &ex) {
                mtp::error("Active session lost, rescanning: ", ex.what());
                disconnectLocked();
            }
        }

        auto ctx = std::make_shared<mtp::usb::Context>();
        std::ostringstream out;
        out << "{\"devices\":[";
        bool firstDevice = true;
        bool busyDetected = false;
        std::vector<std::string> busyVendors;

        for (const auto &desc : ctx->GetDevices()) {
            mtp::u16 vid = 0, pid = 0;
            try {
                vid = desc->GetVendorId();
                pid = desc->GetProductId();
            } catch (...) {
                continue;
            }
            if (vid == 0x05ac) continue;
            try {
                auto dev = mtp::Device::Open(ctx, desc, /*claimInterface=*/true, /*resetDevice=*/false);
                if (!dev) {
                    if (isKnownMobileOrCameraVendor(vid)) {
                        busyDetected = true;
                        busyVendors.push_back(hex4(vid) + ":" + hex4(pid));
                    }
                    continue;
                }
                auto sess = openSessionWithRetry(dev);
                std::string vHex = hex4(vid), pHex = hex4(pid), filt = vHex + ":" + pHex;
                std::string rec = serializeDeviceRecord(filt, vHex, pHex, sess);
                if (!firstDevice) out << ",";
                firstDevice = false;
                out << rec;

                if (!session) {
                    device = dev;
                    session = sess;
                    vidHex = vHex;
                    pidHex = pHex;
                    activeFilter = filt;
                }
            } catch (const mtp::usb::DeviceBusyException &ex) {
                busyDetected = true;
                busyVendors.push_back(hex4(vid) + ":" + hex4(pid));
                mtp::error("Device busy: ", ex.what());
            } catch (const std::exception &ex) {
                std::string msg = ex.what();
                if (isKnownMobileOrCameraVendor(vid) || msg.find("e00002c5") != std::string::npos) {
                    busyDetected = true;
                    busyVendors.push_back(hex4(vid) + ":" + hex4(pid));
                }
                mtp::error("Probe failed for ", hex4(vid), ":", hex4(pid), ": ", msg);
            }
        }
        out << "],\"busyDetected\":" << (busyDetected ? "true" : "false") << ",\"busyDevices\":[";
        for (size_t i = 0; i < busyVendors.size(); ++i) {
            if (i > 0) out << ",";
            out << jsonEscape(busyVendors[i]);
        }
        out << "],\"httpPort\":" << httpPort << ",\"httpToken\":" << jsonEscape(httpToken) << "}";
        return out.str();
    }
};

std::string queryParam(const std::string &query, const std::string &key) {
    std::string needle = key + "=";
    size_t pos = 0;
    while (pos < query.size()) {
        size_t amp = query.find('&', pos);
        std::string pair = (amp == std::string::npos) ? query.substr(pos) : query.substr(pos, amp - pos);
        if (pair.rfind(needle, 0) == 0) {
            return pair.substr(needle.size());
        }
        if (amp == std::string::npos) break;
        pos = amp + 1;
    }
    return "";
}

void sendHttpError(int fd, int code, const std::string &reason) {
    std::ostringstream oss;
    oss << "HTTP/1.1 " << code << " " << reason << "\r\n"
        << "Content-Length: 0\r\nConnection: close\r\n\r\n";
    std::string s = oss.str();
    sendAll(fd, s.data(), s.size());
}

void handleHttpClient(int fd, PersistentSession *holder) {
    struct timeval tv{};
    tv.tv_sec = 20;
    tv.tv_usec = 0;
    ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    ::setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    std::string req;
    char buf[4096];
    while (req.find("\r\n\r\n") == std::string::npos && req.size() < 32768) {
        ssize_t n = ::recv(fd, buf, sizeof(buf), 0);
        if (n <= 0) {
            ::close(fd);
            return;
        }
        req.append(buf, static_cast<size_t>(n));
    }

    size_t lineEnd = req.find("\r\n");
    if (lineEnd == std::string::npos) {
        ::close(fd);
        return;
    }
    std::string reqLine = req.substr(0, lineEnd);
    std::istringstream rls(reqLine);
    std::string method, target;
    rls >> method >> target;
    if (method != "GET" && method != "HEAD") {
        sendHttpError(fd, 405, "Method Not Allowed");
        ::close(fd);
        return;
    }

    std::string path = target;
    std::string query;
    size_t qpos = target.find('?');
    if (qpos != std::string::npos) {
        path = target.substr(0, qpos);
        query = target.substr(qpos + 1);
    }

    // Parse /mtp/<token>/<kind>/<objectId>[/<filename>]
    std::string prefix = "/mtp/" + holder->httpToken + "/";
    if (path.rfind(prefix, 0) != 0) {
        sendHttpError(fd, 403, "Forbidden");
        ::close(fd);
        return;
    }
    std::string rest = path.substr(prefix.size());
    size_t s1 = rest.find('/');
    if (s1 == std::string::npos) {
        sendHttpError(fd, 400, "Bad Request");
        ::close(fd);
        return;
    }
    std::string endpoint = rest.substr(0, s1);
    std::string after1 = rest.substr(s1 + 1);
    size_t s2 = after1.find('/');
    std::string oidStr = (s2 == std::string::npos) ? after1 : after1.substr(0, s2);
    std::string filename = (s2 == std::string::npos) ? "" : after1.substr(s2 + 1);
    mtp::u32 oidRaw = static_cast<mtp::u32>(std::strtoul(oidStr.c_str(), nullptr, 10));
    std::string filter = queryParam(query, "filter");
    uint64_t hintSize = static_cast<uint64_t>(std::strtoull(queryParam(query, "size").c_str(), nullptr, 10));

    // Parse Range header if present.
    bool hasRange = false;
    uint64_t rangeStart = 0;
    uint64_t rangeEnd = UINT64_MAX;
    {
        std::istringstream hs(req.substr(lineEnd + 2));
        std::string hline;
        while (std::getline(hs, hline)) {
            if (!hline.empty() && hline.back() == '\r') hline.pop_back();
            if (hline.empty()) break;
            if (hline.size() > 6 && ::strncasecmp(hline.c_str(), "Range:", 6) == 0) {
                std::string val = trimString(hline.substr(6));
                if (val.rfind("bytes=", 0) == 0) {
                    std::string spec = val.substr(6);
                    size_t dash = spec.find('-');
                    if (dash != std::string::npos) {
                        std::string a = spec.substr(0, dash);
                        std::string b = spec.substr(dash + 1);
                        if (!a.empty()) {
                            hasRange = true;
                            rangeStart = static_cast<uint64_t>(std::strtoull(a.c_str(), nullptr, 10));
                            if (!b.empty()) {
                                rangeEnd = static_cast<uint64_t>(std::strtoull(b.c_str(), nullptr, 10));
                            }
                        }
                    }
                }
            }
        }
    }

    if (endpoint == "thumb") {
        std::string kind = queryParam(query, "kind");
        std::vector<uint8_t> bytes;
        std::string contentType = "image/jpeg";
        {
            std::lock_guard<std::mutex> lock(holder->mu);
            std::string err;
            if (holder->ensureConnectedLocked(filter, err)) {
                try {
                    auto mem = std::make_shared<MemoryOutputStream>(4 * 1024 * 1024);
                    holder->session->GetThumb(mtp::ObjectId(oidRaw), mem);
                    bytes = mem->bytes();
                } catch (...) {
                    bytes.clear();
                }
                // Fallback for photos whose MTP info didn't provide an embedded thumb (<= 16 MB).
                if (bytes.empty() && kind == "photo" && (hintSize == 0 || hintSize <= 16ULL * 1024ULL * 1024ULL)) {
                    try {
                        auto mem = std::make_shared<MemoryOutputStream>(16 * 1024 * 1024);
                        holder->session->GetObject(mtp::ObjectId(oidRaw), mem);
                        bytes = mem->bytes();
                        if (!filename.empty()) contentType = mimeForPath(filename);
                    } catch (...) {
                        bytes.clear();
                    }
                }
            }
        }
        if (bytes.empty()) {
            sendHttpError(fd, 404, "Not Found");
            ::close(fd);
            return;
        }
        std::ostringstream hdr;
        hdr << "HTTP/1.1 200 OK\r\n"
            << "Content-Type: " << contentType << "\r\n"
            << "Content-Length: " << bytes.size() << "\r\n"
            << "Cache-Control: private, max-age=3600\r\n"
            << "Connection: close\r\n\r\n";
        std::string h = hdr.str();
        if (sendAll(fd, h.data(), h.size()) && method == "GET") {
            sendAll(fd, bytes.data(), bytes.size());
        }
        ::close(fd);
        return;
    }

    if (endpoint == "object") {
        uint64_t totalSize = hintSize;
        std::string mime = mimeForPath(filename);
        bool supportsPartial = false;

        {
            std::lock_guard<std::mutex> lock(holder->mu);
            std::string err;
            if (!holder->ensureConnectedLocked(filter, err)) {
                sendHttpError(fd, 503, "Device Unavailable");
                ::close(fd);
                return;
            }
            try {
                if (totalSize == 0) {
                    auto info = holder->session->GetObjectInfo(mtp::ObjectId(oidRaw));
                    totalSize = resolveObjectSize(holder->session, mtp::ObjectId(oidRaw), info);
                    if (filename.empty()) mime = mimeForPath(info.Filename);
                }
                const auto &di = holder->session->GetDeviceInfo();
                supportsPartial = di.Supports(mtp::OperationCode::GetPartialObject64) ||
                                  di.Supports(mtp::OperationCode::GetPartialObject);
            } catch (...) {
                sendHttpError(fd, 404, "Not Found");
                ::close(fd);
                return;
            }
        }

        if (totalSize == 0) {
            sendHttpError(fd, 404, "Empty Object");
            ::close(fd);
            return;
        }

        if (hasRange && supportsPartial) {
            if (rangeStart >= totalSize) {
                std::ostringstream oss;
                oss << "HTTP/1.1 416 Range Not Satisfiable\r\n"
                    << "Content-Range: bytes */" << totalSize << "\r\n"
                    << "Content-Length: 0\r\nConnection: close\r\n\r\n";
                std::string s = oss.str();
                sendAll(fd, s.data(), s.size());
                ::close(fd);
                return;
            }
            if (rangeEnd >= totalSize) rangeEnd = totalSize - 1;
            uint64_t len = rangeEnd - rangeStart + 1;
            std::ostringstream hdr;
            hdr << "HTTP/1.1 206 Partial Content\r\n"
                << "Content-Type: " << mime << "\r\n"
                << "Accept-Ranges: bytes\r\n"
                << "Content-Range: bytes " << rangeStart << "-" << rangeEnd << "/" << totalSize << "\r\n"
                << "Content-Length: " << len << "\r\n"
                << "Connection: close\r\n\r\n";
            std::string h = hdr.str();
            if (!sendAll(fd, h.data(), h.size()) || method == "HEAD") {
                ::close(fd);
                return;
            }
            constexpr uint32_t ChunkSize = 512 * 1024;
            uint64_t offset = rangeStart;
            uint64_t remaining = len;
            uint64_t sentTotal = 0;
            auto lastReport = std::chrono::steady_clock::now();
            while (remaining > 0) {
                uint32_t want = static_cast<uint32_t>(std::min<uint64_t>(remaining, ChunkSize));
                mtp::ByteArray chunk;
                {
                    std::lock_guard<std::mutex> lock(holder->mu);
                    std::string err;
                    if (!holder->ensureConnectedLocked(filter, err)) break;
                    try {
                        chunk = holder->session->GetPartialObject(mtp::ObjectId(oidRaw), offset, want);
                    } catch (const std::exception &ex) {
                        mtp::error("GetPartialObject failed at ", offset, ": ", ex.what());
                        break;
                    }
                }
                if (chunk.empty()) break;
                if (!sendAll(fd, chunk.data(), chunk.size())) break;
                offset += chunk.size();
                remaining -= chunk.size();
                sentTotal += chunk.size();
                auto now = std::chrono::steady_clock::now();
                if (now - lastReport >= std::chrono::milliseconds(100)) {
                    lastReport = now;
                    std::cerr << "STREAM " << oidRaw << " " << sentTotal << " " << totalSize << std::endl;
                }
            }
            ::close(fd);
            return;
        }

        // Full 200 OK stream (uses GetPartialObject chunks when supported so concurrent UI ops stay responsive!)
        std::ostringstream hdr;
        hdr << "HTTP/1.1 200 OK\r\n"
            << "Content-Type: " << mime << "\r\n"
            << "Accept-Ranges: " << (supportsPartial ? "bytes" : "none") << "\r\n"
            << "Content-Length: " << totalSize << "\r\n"
            << "Connection: close\r\n\r\n";
        std::string h = hdr.str();
        if (!sendAll(fd, h.data(), h.size()) || method == "HEAD") {
            ::close(fd);
            return;
        }
        if (supportsPartial) {
            constexpr uint32_t ChunkSize = 512 * 1024;
            uint64_t offset = 0;
            auto lastReport = std::chrono::steady_clock::now();
            while (offset < totalSize) {
                uint32_t want = static_cast<uint32_t>(std::min<uint64_t>(totalSize - offset, ChunkSize));
                mtp::ByteArray chunk;
                {
                    std::lock_guard<std::mutex> lock(holder->mu);
                    std::string err;
                    if (!holder->ensureConnectedLocked(filter, err)) break;
                    try {
                        chunk = holder->session->GetPartialObject(mtp::ObjectId(oidRaw), offset, want);
                    } catch (...) {
                        break;
                    }
                }
                if (chunk.empty()) break;
                if (!sendAll(fd, chunk.data(), chunk.size())) break;
                offset += chunk.size();
                auto now = std::chrono::steady_clock::now();
                if (now - lastReport >= std::chrono::milliseconds(100)) {
                    lastReport = now;
                    std::cerr << "STREAM " << oidRaw << " " << offset << " " << totalSize << std::endl;
                }
            }
        } else {
            std::lock_guard<std::mutex> lock(holder->mu);
            std::string err;
            if (holder->ensureConnectedLocked(filter, err)) {
                try {
                    auto sockStream = std::make_shared<SocketOutputStream>(fd);
                    holder->session->GetObject(mtp::ObjectId(oidRaw), sockStream);
                } catch (...) {
                }
            }
        }
        ::close(fd);
        return;
    }

    sendHttpError(fd, 404, "Not Found");
    ::close(fd);
}

int startLoopbackHttpServer(PersistentSession *holder, std::atomic<bool> *running, std::thread &serverThread) {
    int srv = ::socket(AF_INET, SOCK_STREAM, 0);
    if (srv < 0) return -1;
    int yes = 1;
    ::setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

    struct sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0; // ephemeral port
    if (::bind(srv, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr)) != 0) {
        ::close(srv);
        return -1;
    }
    if (::listen(srv, 16) != 0) {
        ::close(srv);
        return -1;
    }
    socklen_t alen = sizeof(addr);
    if (::getsockname(srv, reinterpret_cast<struct sockaddr *>(&addr), &alen) != 0) {
        ::close(srv);
        return -1;
    }
    holder->httpPort = ntohs(addr.sin_port);
    holder->httpToken = randomHexToken();

    serverThread = std::thread([srv, holder, running]() {
        while (running->load()) {
            struct sockaddr_in caddr{};
            socklen_t clen = sizeof(caddr);
            int client = ::accept(srv, reinterpret_cast<struct sockaddr *>(&caddr), &clen);
            if (client < 0) {
                if (!running->load()) break;
                continue;
            }
            std::thread(handleHttpClient, client, holder).detach();
        }
        ::close(srv);
    });
    return srv;
}

std::vector<std::string> splitTabs(const std::string &line) {
    std::vector<std::string> parts;
    size_t start = 0;
    while (true) {
        size_t pos = line.find('\t', start);
        if (pos == std::string::npos) {
            parts.push_back(line.substr(start));
            break;
        }
        parts.push_back(line.substr(start, pos - start));
        start = pos + 1;
    }
    return parts;
}

int cmdVersion() {
    std::cout << "{\"version\":\"1.2\",\"aftVersion\":" << jsonEscape(mtp::GetVersion())
              << ",\"backend\":\"android-file-transfer-linux-darwin-iokit-http-stream\"}\n";
    return 0;
}

int cmdServe() {
    ::signal(SIGPIPE, SIG_IGN);
    PersistentSession holder;
    std::atomic<bool> running(true);
    std::thread httpThread;
    int listenFd = startLoopbackHttpServer(&holder, &running, httpThread);

    std::string line;
    while (std::getline(std::cin, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.empty()) continue;
        auto parts = splitTabs(line);
        const std::string &op = parts[0];

        if (op == "QUIT") {
            {
                std::lock_guard<std::mutex> lock(holder.mu);
                holder.disconnectLocked();
            }
            std::cout << "{\"ok\":true}" << std::endl;
            break;
        } else if (op == "DISCONNECT") {
            {
                std::lock_guard<std::mutex> lock(holder.mu);
                holder.disconnectLocked();
            }
            std::cout << "{\"ok\":true}" << std::endl;
        } else if (op == "DEVICES") {
            try {
                std::lock_guard<std::mutex> lock(holder.mu);
                std::cout << holder.scanDevicesJSONLocked() << std::endl;
            } catch (const std::exception &ex) {
                std::cout << "{\"devices\":[],\"busyDetected\":false,\"httpPort\":" << holder.httpPort
                          << ",\"httpToken\":" << jsonEscape(holder.httpToken)
                          << ",\"error\":" << jsonEscape(ex.what()) << "}" << std::endl;
            }
        } else if (op == "LIST" && parts.size() >= 4) {
            const std::string &filter = parts[1];
            mtp::u32 storageId = static_cast<mtp::u32>(std::strtoul(parts[2].c_str(), nullptr, 0));
            mtp::u32 parentId = static_cast<mtp::u32>(std::strtoul(parts[3].c_str(), nullptr, 0));
            bool done = false;
            std::string lastErr;
            for (int attempt = 0; attempt < 2 && !done; ++attempt) {
                try {
                    std::lock_guard<std::mutex> lock(holder.mu);
                    if (!holder.ensureConnectedLocked(filter, lastErr)) break;
                    std::cout << listObjectsInSession(holder.session, storageId, parentId) << std::endl;
                    done = true;
                } catch (const std::exception &ex) {
                    lastErr = ex.what();
                    mtp::error("LIST attempt ", attempt + 1, " failed: ", lastErr);
                    {
                        std::lock_guard<std::mutex> lock(holder.mu);
                        holder.disconnectLocked();
                    }
                    std::this_thread::sleep_for(std::chrono::milliseconds(150));
                }
            }
            if (!done) {
                std::cout << "{\"entries\":[],\"error\":" << jsonEscape(lastErr.empty() ? "Folder read failed" : lastErr) << "}" << std::endl;
            }
        } else if (op == "GET" && parts.size() >= 4) {
            const std::string &filter = parts[1];
            mtp::u32 objectId = static_cast<mtp::u32>(std::strtoul(parts[2].c_str(), nullptr, 0));
            const std::string &destPath = parts[3];
            std::string err;
            try {
                std::lock_guard<std::mutex> lock(holder.mu);
                if (!holder.ensureConnectedLocked(filter, err)) {
                    std::cout << "{\"ok\":false,\"error\":" << jsonEscape(err) << "}" << std::endl;
                } else {
                    std::cout << getObjectInSession(holder.session, objectId, destPath) << std::endl;
                }
            } catch (const std::exception &ex) {
                std::lock_guard<std::mutex> lock(holder.mu);
                holder.disconnectLocked();
                std::cout << "{\"ok\":false,\"error\":" << jsonEscape(ex.what()) << "}" << std::endl;
            }
        } else if (op == "THUMB" && parts.size() >= 4) {
            const std::string &filter = parts[1];
            mtp::u32 objectId = static_cast<mtp::u32>(std::strtoul(parts[2].c_str(), nullptr, 0));
            const std::string &destPath = parts[3];
            std::string err;
            try {
                std::lock_guard<std::mutex> lock(holder.mu);
                if (!holder.ensureConnectedLocked(filter, err)) {
                    std::cout << "{\"ok\":false,\"error\":" << jsonEscape(err) << "}" << std::endl;
                } else {
                    std::cout << getThumbInSession(holder.session, objectId, destPath) << std::endl;
                }
            } catch (const std::exception &ex) {
                std::cout << "{\"ok\":false,\"error\":" << jsonEscape(ex.what()) << "}" << std::endl;
            }
        } else {
            std::cout << "{\"ok\":false,\"entries\":[],\"error\":\"Unknown command\"}" << std::endl;
        }
    }

    running.store(false);
    if (listenFd >= 0) {
        ::shutdown(listenFd, SHUT_RDWR);
        ::close(listenFd);
    }
    if (httpThread.joinable()) {
        httpThread.detach();
    }
    std::lock_guard<std::mutex> lock(holder.mu);
    holder.disconnectLocked();
    return 0;
}

} // namespace

int main(int argc, char **argv) {
    mtp::g_debug = false;
    if (argc < 2) {
        std::cout << "{\"entries\":[],\"error\":\"Missing command\"}\n";
        return 2;
    }
    std::string cmd = argv[1];
    try {
        if (cmd == "--version" || cmd == "version") {
            return cmdVersion();
        }
        if (cmd == "serve") {
            return cmdServe();
        }
        PersistentSession holder;
        if (cmd == "devices") {
            std::cout << holder.scanDevicesJSONLocked() << "\n";
            holder.disconnectLocked();
            return 0;
        }
        if (cmd == "list" && argc >= 5) {
            std::string filter = argv[2];
            mtp::u32 storageId = static_cast<mtp::u32>(std::strtoul(argv[3], nullptr, 0));
            mtp::u32 parentId = static_cast<mtp::u32>(std::strtoul(argv[4], nullptr, 0));
            std::string err;
            if (!holder.ensureConnectedLocked(filter, err)) {
                std::cout << "{\"entries\":[],\"error\":" << jsonEscape(err) << "}\n";
                return 1;
            }
            std::cout << listObjectsInSession(holder.session, storageId, parentId) << "\n";
            holder.disconnectLocked();
            return 0;
        }
        if (cmd == "get" && argc >= 5) {
            std::string filter = argv[2];
            mtp::u32 objectId = static_cast<mtp::u32>(std::strtoul(argv[3], nullptr, 0));
            std::string destPath = argv[4];
            std::string err;
            if (!holder.ensureConnectedLocked(filter, err)) {
                std::cout << "{\"ok\":false,\"error\":" << jsonEscape(err) << "}\n";
                return 1;
            }
            std::cout << getObjectInSession(holder.session, objectId, destPath) << "\n";
            holder.disconnectLocked();
            return 0;
        }
        if (cmd == "thumb" && argc >= 5) {
            std::string filter = argv[2];
            mtp::u32 objectId = static_cast<mtp::u32>(std::strtoul(argv[3], nullptr, 0));
            std::string destPath = argv[4];
            std::string err;
            if (!holder.ensureConnectedLocked(filter, err)) {
                std::cout << "{\"ok\":false,\"error\":" << jsonEscape(err) << "}\n";
                return 1;
            }
            std::cout << getThumbInSession(holder.session, objectId, destPath) << "\n";
            holder.disconnectLocked();
            return 0;
        }
        std::cout << "{\"entries\":[],\"error\":\"Invalid arguments\"}\n";
        return 2;
    } catch (const std::exception &ex) {
        std::cout << "{\"ok\":false,\"entries\":[],\"error\":" << jsonEscape(ex.what()) << "}\n";
        return 1;
    }
}
