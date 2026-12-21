/*
 * Open Media Player — Native macOS MTP Helper
 * Powered by android-file-transfer-linux (LGPL-2.1) Darwin IOKit USB backend.
 *
 * Commands:
 *   omp-mtp-helper --version
 *   omp-mtp-helper devices
 *   omp-mtp-helper list <filter> <storageId> <parentId>
 *   omp-mtp-helper get <filter> <objectId> <destPath>
 *   omp-mtp-helper thumb <filter> <objectId> <destPath>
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

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <iomanip>
#include <iostream>
#include <memory>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

namespace {

std::string jsonEscape(const std::string &input) {
    std::string out;
    out.reserve(input.size() + 8);
    out.push_back('"');
    for (unsigned char c : input) {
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
    }
    out.push_back('"');
    return out;
}

std::string hex4(mtp::u16 value) {
    char buf[8];
    std::snprintf(buf, sizeof(buf), "%04x", static_cast<unsigned int>(value));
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
        if (!friendly.empty()) {
            return friendly;
        }
    } catch (...) {
    }
    std::string model = trimString(info.Model);
    std::string mfg = trimString(info.Manufacturer);
    if (!model.empty()) {
        if (!mfg.empty() && model.find(mfg) == std::string::npos) {
            return mfg + " " + model;
        }
        return model;
    }
    if (!mfg.empty()) {
        return mfg;
    }
    return "Android / MTP Device";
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
    case 0x04e8: // Samsung
    case 0x18d1: // Google
    case 0x2717: // Xiaomi / Redmi / POCO
    case 0x22d9: // OPPO / OnePlus / Realme
    case 0x2a70: // OnePlus
    case 0x2d95: // vivo
    case 0x12d1: // Huawei / Honor
    case 0x0fce: // Sony
    case 0x22b8: // Motorola
    case 0x0bb4: // HTC
    case 0x1004: // LG
    case 0x0b05: // ASUS
    case 0x17ef: // Lenovo
    case 0x19d2: // ZTE
    case 0x2ae5: // Fairphone
    case 0x04a9: // Canon
    case 0x04b0: // Nikon
    case 0x054c: // Sony Camera
    case 0x04cb: // Fujifilm
    case 0x2672: // GoPro
    case 0x2ca3: // DJI
    case 0x091e: // Garmin
    case 0x2833: // Meta Quest
        return true;
    default:
        return false;
    }
}

int cmdVersion() {
    std::cout << "{\"version\":\"1.0\",\"aftVersion\":" << jsonEscape(mtp::GetVersion())
              << ",\"backend\":\"android-file-transfer-linux-darwin-iokit\"}\n";
    return 0;
}

int cmdDevices() {
    auto ctx = std::make_shared<mtp::usb::Context>();
    std::ostringstream out;
    out << "{\"devices\":[";
    bool firstDevice = true;
    bool busyDetected = false;
    std::vector<std::string> busyVendors;

    for (const auto &desc : ctx->GetDevices()) {
        mtp::u16 vid = 0;
        mtp::u16 pid = 0;
        try {
            vid = desc->GetVendorId();
            pid = desc->GetProductId();
        } catch (...) {
            continue;
        }
        // Never touch Apple system USB hubs/keyboards/trackpads.
        if (vid == 0x05ac) {
            continue;
        }
        try {
            auto device = mtp::Device::Open(ctx, desc, /*claimInterface=*/true, /*resetDevice=*/false);
            if (!device) {
                if (isKnownMobileOrCameraVendor(vid)) {
                    busyDetected = true;
                    busyVendors.push_back(hex4(vid) + ":" + hex4(pid));
                }
                continue;
            }
            auto session = device->OpenSession(1);
            const auto &info = session->GetDeviceInfo();
            std::string friendly = resolveFriendlyName(session, info);
            std::string serial = trimString(info.SerialNumber);
            std::string mfg = trimString(info.Manufacturer);
            std::string model = trimString(info.Model);
            std::string filter = hex4(vid) + ":" + hex4(pid);
            std::string devId = filter + (serial.empty() ? "" : (":" + serial));

            if (!firstDevice) {
                out << ",";
            }
            firstDevice = false;
            out << "{\"id\":" << jsonEscape(devId)
                << ",\"filter\":" << jsonEscape(filter)
                << ",\"vendorId\":" << jsonEscape(hex4(vid))
                << ",\"productId\":" << jsonEscape(hex4(pid))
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
                        if (sname.empty()) {
                            sname = "Storage " + std::to_string(sid.Id);
                        }
                        if (!firstStorage) {
                            out << ",";
                        }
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
    out << "]}\n";
    std::cout << out.str();
    return 0;
}

mtp::DevicePtr openFilteredDevice(const std::string &filter) {
    auto ctx = std::make_shared<mtp::usb::Context>();
    auto device = mtp::Device::FindFirst(ctx, filter, /*claimInterface=*/true, /*resetDevice=*/false);
    if (!device && !filter.empty()) {
        device = mtp::Device::FindFirst(ctx, "", /*claimInterface=*/true, /*resetDevice=*/false);
    }
    return device;
}

int cmdList(const std::string &filter, mtp::u32 storageRaw, mtp::u32 parentRaw) {
    auto device = openFilteredDevice(filter);
    if (!device) {
        std::cout << "{\"error\":\"MTP device not found or busy\",\"entries\":[]}\n";
        return 1;
    }
    auto session = device->OpenSession(1);
    mtp::StorageId storageId = storageRaw == 0 ? mtp::Session::AllStorages : mtp::StorageId(storageRaw);
    mtp::ObjectId parentId = parentRaw == 0 ? mtp::Session::Root : mtp::ObjectId(parentRaw);

    auto handles = session->GetObjectHandles(storageId, mtp::ObjectFormat::Any, parentId);
    std::ostringstream out;
    out << "{\"entries\":[";
    bool first = true;
    for (const auto &oid : handles.ObjectHandles) {
        try {
            auto info = session->GetObjectInfo(oid);
            if (info.Filename.empty()) {
                continue;
            }
            bool isFolder = (info.ObjectFormat == mtp::ObjectFormat::Association);
            mtp::u64 size = isFolder ? 0 : resolveObjectSize(session, oid, info);
            bool hasThumb = (!isFolder && info.ThumbCompressedSize > 0);
            if (!first) {
                out << ",";
            }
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
    out << "]}\n";
    std::cout << out.str();
    return 0;
}

int cmdGet(const std::string &filter, mtp::u32 objectRaw, const std::string &destPath) {
    auto device = openFilteredDevice(filter);
    if (!device) {
        std::cout << "{\"ok\":false,\"error\":\"MTP device not found or busy\"}\n";
        return 1;
    }
    auto session = device->OpenSession(1);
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
            std::cout << "{\"ok\":false,\"error\":\"Failed to finalize downloaded file\"}\n";
            return 1;
        }
        std::cerr << "PROGRESS " << bytes << " " << (total > 0 ? total : bytes) << std::endl;
        std::cout << "{\"ok\":true,\"path\":" << jsonEscape(destPath) << ",\"bytes\":" << bytes << "}\n";
        return 0;
    } catch (const std::exception &ex) {
        ::unlink(partPath.c_str());
        std::cout << "{\"ok\":false,\"error\":" << jsonEscape(ex.what()) << "}\n";
        return 1;
    }
}

int cmdThumb(const std::string &filter, mtp::u32 objectRaw, const std::string &destPath) {
    auto device = openFilteredDevice(filter);
    if (!device) {
        std::cout << "{\"ok\":false,\"error\":\"MTP device not found\"}\n";
        return 1;
    }
    auto session = device->OpenSession(1);
    mtp::ObjectId oid(objectRaw);
    std::string partPath = destPath + ".part";
    try {
        auto stream = std::make_shared<FileOutputStream>(partPath, 0, false);
        session->GetThumb(oid, stream);
        mtp::u64 bytes = stream->bytesWritten();
        stream.reset();
        if (bytes == 0) {
            ::unlink(partPath.c_str());
            std::cout << "{\"ok\":false,\"error\":\"Empty thumbnail\"}\n";
            return 1;
        }
        if (::rename(partPath.c_str(), destPath.c_str()) != 0) {
            ::unlink(partPath.c_str());
            std::cout << "{\"ok\":false,\"error\":\"Rename failed\"}\n";
            return 1;
        }
        std::cout << "{\"ok\":true,\"path\":" << jsonEscape(destPath) << ",\"bytes\":" << bytes << "}\n";
        return 0;
    } catch (const std::exception &ex) {
        ::unlink(partPath.c_str());
        std::cout << "{\"ok\":false,\"error\":" << jsonEscape(ex.what()) << "}\n";
        return 1;
    }
}

} // namespace

int main(int argc, char **argv) {
    mtp::g_debug = false;
    if (argc < 2) {
        std::cout << "{\"error\":\"Missing command\"}\n";
        return 2;
    }
    std::string cmd = argv[1];
    try {
        if (cmd == "--version" || cmd == "version") {
            return cmdVersion();
        }
        if (cmd == "devices") {
            return cmdDevices();
        }
        if (cmd == "list" && argc >= 5) {
            std::string filter = argv[2];
            mtp::u32 storageId = static_cast<mtp::u32>(std::strtoul(argv[3], nullptr, 0));
            mtp::u32 parentId = static_cast<mtp::u32>(std::strtoul(argv[4], nullptr, 0));
            return cmdList(filter, storageId, parentId);
        }
        if (cmd == "get" && argc >= 5) {
            std::string filter = argv[2];
            mtp::u32 objectId = static_cast<mtp::u32>(std::strtoul(argv[3], nullptr, 0));
            std::string destPath = argv[4];
            return cmdGet(filter, objectId, destPath);
        }
        if (cmd == "thumb" && argc >= 5) {
            std::string filter = argv[2];
            mtp::u32 objectId = static_cast<mtp::u32>(std::strtoul(argv[3], nullptr, 0));
            std::string destPath = argv[4];
            return cmdThumb(filter, objectId, destPath);
        }
        std::cout << "{\"error\":\"Invalid arguments\"}\n";
        return 2;
    } catch (const std::exception &ex) {
        std::cout << "{\"error\":" << jsonEscape(ex.what()) << "}\n";
        return 1;
    }
}
