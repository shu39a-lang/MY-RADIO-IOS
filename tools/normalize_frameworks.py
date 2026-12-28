"""声の部品（実機用）を App Store の検査に合う形にそろえる。
検査では、Info.plist の MinimumOSVersion と実行ファイル内の最低iOSが一致している必要がある。
配布元の値はずれているので、両方をアプリの対応iOSに合わせ、arm64だけの形にする。
署名は、アプリに入れるときに Xcode が付け直す。"""
import pathlib, plistlib, re, struct, sys

root = pathlib.Path(__file__).resolve().parent.parent
minimum = re.search(r"iOS: '([\d.]+)'", (root / 'project.yml').read_text()).group(1)
major, minor = (int(x) for x in (minimum + '.0').split('.')[:2])
packed = major << 16 | minor << 8


def thin(data):
    if data[:4] != b'\xca\xfe\xba\xbe':
        return data
    for i in range(struct.unpack('>I', data[4:8])[0]):
        cpu, _, offset, size, _ = struct.unpack('>5I', data[8 + 20 * i:28 + 20 * i])
        if cpu == 0x100000C:
            return data[offset:offset + size]
    sys.exit('arm64 slice not found')


def set_minimum(data):
    data = bytearray(data)
    if data[:4] != b'\xcf\xfa\xed\xfe':
        sys.exit('not a 64-bit Mach-O file')
    offset, found = 32, 0
    for _ in range(struct.unpack('<I', data[16:20])[0]):
        command, size = struct.unpack('<II', data[offset:offset + 8])
        if command == 0x25:      # LC_VERSION_MIN_IPHONEOS
            struct.pack_into('<I', data, offset + 8, packed); found += 1
        elif command == 0x32:    # LC_BUILD_VERSION
            struct.pack_into('<I', data, offset + 12, packed); found += 1
        offset += size
    if found != 1:
        sys.exit('unexpected version records: %d' % found)
    return bytes(data)


frameworks = sorted(root.glob('Vendor/*.xcframework/ios-arm64/*.framework'))
if len(frameworks) != 2:
    sys.exit('expected 2 device frameworks, found %d' % len(frameworks))
for framework in frameworks:
    info = framework / 'Info.plist'
    values = plistlib.loads(info.read_bytes())
    values['MinimumOSVersion'] = '%d.%d' % (major, minor)
    info.write_bytes(plistlib.dumps(values))
    binary = framework / values['CFBundleExecutable']
    binary.write_bytes(set_minimum(thin(binary.read_bytes())))
    print(framework.name, 'minimum iOS', values['MinimumOSVersion'])
