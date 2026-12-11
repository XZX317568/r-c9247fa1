#!/usr/bin/env python3
# extract-xcresult-screenshots.py
#
# 从 xcodebuild test 产生的 .xcresult bundle 里导出全部 XCTAttachment 截图，
# 保存为 PNG 文件。macos runner 自带 python3 与 xcresulttool，无第三方依赖。
#
# 用法:
#   python3 Scripts/extract-xcresult-screenshots.py <result.xcresult> <输出目录>
#
# 工作机制:
#   1. xcresulttool get --legacy --path X --format json 拿 tests 节点
#   2. 递归遍历 testable-summaries -> tests -> subtests -> ... 收集
#      每个测试节点的 activitySummaries(旧格式) / 附件引用
#   3. Xcode 16+ 的附件引用统一走 --legacy 输出里的 attachment 对象
#      （含 payloadRef.id）；对每个 id 用
#      xcresulttool export --legacy --type file --id <id> 导出字节
#
# 设计取舍: 截图测试在 UI 进程里用 XCTAttachment(lifetime: .keepAlways) 保存，
# xcresult 是唯一传输通道。若 xcresulttool 的 schema 变动导致提取不到附件，
# 脚本输出诊断但不以非零码失败之外做任何事——CI 步骤本身有 continue-on-error。

import json
import subprocess
import sys
import os


def run_xcresulttool(args, xcresult):
    cmd = ["xcrun", "xcresulttool", "get", "--legacy", "--path", xcresult,
           "--format", "json"] + args
    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode != 0:
        raise RuntimeError(f"xcresulttool failed: {out.stderr.strip()}")
    return json.loads(out.stdout)


def collect_attachments(node, found):
    """递归遍历 tests json，收集所有带 payloadRef 的 attachment 对象。"""
    if isinstance(node, dict):
        values = node.get("_values")
        if isinstance(values, list):
            for v in values:
                collect_attachments(v, found)
        for key, val in node.items():
            if key == "_values":
                continue
            if isinstance(val, dict) and "payloadRef" in val:
                ref = val.get("payloadRef") or {}
                rid = ref.get("id")
                name = val.get("name")
                if isinstance(rid, str):
                    found.append((name or rid[:8], rid))
            collect_attachments(val, found)
    elif isinstance(node, list):
        for item in node:
            collect_attachments(item, found)


def main():
    if len(sys.argv) != 3:
        print("usage: extract-xcresult-screenshots.py <result.xcresult> <outdir>",
              file=sys.stderr)
        sys.exit(2)

    xcresult, outdir = sys.argv[1], sys.argv[2]
    if not os.path.isdir(xcresult):
        print(f"xcresult not found: {xcresult}", file=sys.stderr)
        sys.exit(1)
    os.makedirs(outdir, exist_ok=True)

    root = run_xcresulttool([], xcresult)
    found = []
    collect_attachments(root, found)

    # 去重（同一附件可能在 summary 里被引用多次）
    seen = set()
    unique = []
    for name, rid in found:
        if rid not in seen:
            seen.add(rid)
            unique.append((name, rid))

    exported = 0
    for name, rid in unique:
        safe = "".join(c if c.isalnum() or c in "-_" else "_" for c in name)
        dest = os.path.join(outdir, f"{safe}.png")
        cmd = ["xcrun", "xcresulttool", "export", "--legacy",
               "--type", "file", "--path", xcresult,
               "--id", rid, "--output-path", dest]
        out = subprocess.run(cmd, capture_output=True, text=True)
        if out.returncode == 0 and os.path.exists(dest):
            exported += 1
            print(f"exported: {dest}")
        else:
            print(f"failed to export attachment {name} ({rid}): "
                  f"{out.stderr.strip()}", file=sys.stderr)

    print(f"done: {exported}/{len(unique)} attachments exported to {outdir}")
    if exported == 0:
        print("no screenshots extracted", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
