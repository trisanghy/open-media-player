# Advanced photo metadata editor / Sửa EXIF nâng cao

Open a photo, right-click Edit media information, then Advanced. The editor discovers local ExifTool in standard install locations or PATH. Install from https://exiftool.org/install.html (macOS: Homebrew `brew install exiftool`; Windows: extract the official executable archive, rename the executable to exiftool.exe, retain its companion directory, and add its directory to PATH or install in Program Files/ExifTool). No automatic install or network upload.

The editor reads EXIF, GPS, XMP, IPTC and available MakerNotes with group-qualified tags. Search/select an existing tag or enter a new qualified tag (e.g. IFD0:Make, ExifIFD:DateTimeOriginal). Values are staged and only written after confirmation. Protected, structural, unsupported or binary tags may not be writable. Enter decimal GPS coordinates; negative latitude means south, negative longitude means west. Remove EXIF GPS clears the EXIF GPS group only; other XMP location fields can be removed individually. ExifTool preserves image pixels without recompression, and its default _original backup is retained. Save reports the actual ExifTool result and rereads tags; verify warnings and resulting values. Existing backups may represent the first edit, not each edit.

## Preview test plan (not executed in this change)
- JPEG and HEIC: read EXIF, write camera/date and GPS, reopen and check coordinates, compare original/edited decoded pixels, confirm backup.
- Test negative latitude/longitude, zero coordinates, missing GPS, invalid input, read-only tags, unavailable ExifTool, Unicode paths, and no changes on cancel.
- Verify both platforms and context-menu entry points; capture real screenshots. Do not use personal photos in public CI.
