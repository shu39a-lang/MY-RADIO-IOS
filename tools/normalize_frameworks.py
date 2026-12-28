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


def first_content_offset(data):
    """ロードコマンドの後ろで、最初に中身が始まる位置。"""
    offset, starts = 32, []
    for _ in range(struct.unpack('<I', data[16:20])[0]):
        command, size = struct.unpack('<II', data[offset:offset + 8])
        if command == 0x19:      # LC_SEGMENT_64
            for i in range(struct.unpack('<I', data[offset + 64:offset + 68])[0]):
                section = offset + 72 + 80 * i
                start = struct.unpack('<I', data[section + 48:section + 52])[0]
                if start:
                    starts.append(start)
        offset += size
    return min(starts)


def set_minimum(data):
    """最低iOSを書き、対象の記録を現在の形（LC_BUILD_VERSION、iOS）にする。
    古い形（LC_VERSION_MIN_IPHONEOS）は App Store の検査で「対象の機種が合わない」と断られる。"""
    data = bytearray(data)
    if data[:4] != b'\xcf\xfa\xed\xfe':
        sys.exit('not a 64-bit Mach-O file')
    count, total = struct.unpack('<II', data[16:24])
    offset, commands, found = 32, [], 0
    for _ in range(count):
        command, size = struct.unpack('<II', data[offset:offset + 8])
        body = bytes(data[offset:offset + size])
        if command == 0x25:      # LC_VERSION_MIN_IPHONEOS
            sdk = struct.unpack('<I', body[12:16])[0]
            body = struct.pack('<6I', 0x32, 24, 2, packed, sdk, 0); found += 1
        elif command == 0x32:    # LC_BUILD_VERSION
            if struct.unpack('<I', body[8:12])[0] != 2:
                sys.exit('not built for iOS devices')
            body = body[:12] + struct.pack('<I', packed) + body[16:]; found += 1
        commands.append(body)
        offset += size
    if found != 1:
        sys.exit('unexpected version records: %d' % found)
    merged = b''.join(commands)
    limit = first_content_offset(data)
    if 32 + len(merged) > limit or any(data[32 + total:32 + len(merged)]):
        sys.exit('no room for the new version record')
    data[32:32 + len(merged)] = merged
    struct.pack_into('<I', data, 20, len(merged))
    return bytes(data)


def drop_signature(data):
    """配布元の署名を外す。残すと、Xcode が署名し直すときに古い識別名を引き継ぎ、
    Info.plist の識別名と合わずに App Store で断られる（90334）。"""
    data = bytearray(data)
    count, total = struct.unpack('<II', data[16:24])
    offset, commands, linkedit, signature, strings_end = 32, [], None, None, None
    for _ in range(count):
        command, size = struct.unpack('<II', data[offset:offset + 8])
        body = bytearray(data[offset:offset + size])
        if command == 0x1D:      # LC_CODE_SIGNATURE
            signature = struct.unpack('<II', body[8:16])
        else:
            if command == 0x19 and bytes(body[8:24]).rstrip(b'\0') == b'__LINKEDIT':
                linkedit = body
            if command == 0x2:       # LC_SYMTAB
                strings_end = sum(struct.unpack('<II', body[16:24]))
            commands.append(body)
        offset += size
    if signature is None:
        return bytes(data)
    start, size = signature
    file_offset, file_size = struct.unpack('<QQ', linkedit[40:56])
    if start + size != len(data) or file_offset + file_size != len(data):
        sys.exit('the signature is not at the end of the file')
    # 署名の前には位置合わせの余白がある。文字列表の終わりがファイルの終わりでないと、
    # Xcode の bitcode_strip が失敗するので、余白も取り除く。
    if strings_end is None or not 0 <= start - strings_end < 16 or any(data[strings_end:start]):
        sys.exit('unexpected data before the signature')
    start = strings_end
    remaining = start - file_offset
    struct.pack_into('<Q', linkedit, 48, remaining)
    struct.pack_into('<Q', linkedit, 32, (remaining + 0x3FFF) & ~0x3FFF)
    merged = b''.join(bytes(c) for c in commands)
    data[32:32 + total] = merged + bytes(total - len(merged))
    struct.pack_into('<II', data, 16, count - 1, len(merged))
    return bytes(data[:start])


frameworks = sorted(root.glob('Vendor/*.xcframework/ios-arm64/*.framework'))
if len(frameworks) != 2:
    sys.exit('expected 2 device frameworks, found %d' % len(frameworks))
for framework in frameworks:
    info = framework / 'Info.plist'
    values = plistlib.loads(info.read_bytes())
    values['MinimumOSVersion'] = '%d.%d' % (major, minor)
    info.write_bytes(plistlib.dumps(values))
    binary = framework / values['CFBundleExecutable']
    binary.write_bytes(drop_signature(set_minimum(thin(binary.read_bytes()))))
    print(framework.name, 'minimum iOS', values['MinimumOSVersion'])
