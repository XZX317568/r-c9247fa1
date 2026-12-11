#!/usr/bin/env python3
# extract-xcresult-screenshots.py
#
# 从 xcodebuild test 产生的 .xcresult bundle 里导出全部 XCTAttachment 截图，
# 保存为 PNG 文件。macos runner 自带 python3 与 xcresulttool，无第三方依赖。
#
# 用法:
#   python3 Scripts/extract-xcresult-screenshots.py <result.xcresult> <输出目录>
#
# 提取策略（按优先级）:
#   1. Xcode 16+ 新 API: xcresulttool get test-results attachments --path X
#      直接列出测试附件（含 payloadRef id）
#   2. 旧版 --legacy JSON 的深度遍历：不对 schema 形状做任何假设，
#      递归找到任意嵌套深度下含 payloadRef 的节点并取其 id
#   导出时对每个 id 依次尝试新格式与 --legacy 格式的 export 命令，
#   直到产出非空文件。

import json
import subprocess
import sys
import os


def run_tool(args):
    out = subprocess.run(["xcrun", "xcresulttool"] + args,
                         capture_output=True, text=True)
    return out.returncode, out.stdout, out.stderr


def name_from_container(container, depth=0):
    """从一个附件节点（或其祖先）里提取人类可读的名字。"""
    if depth > 4 or not isinstance(container, dict):
        return None
    for key in ("name", "filename", "uniformTypeIdentifier"):
        v = container.get(key)
        if isinstance(v, str) and v:
            return v
    values = container.get("_values")
    if isinstance(values, dict):
        return name_from_container(values, depth + 1)
    return None


def unwrap_typed(node):
    """xcresulttool 的 typed JSON 形如 {"_type": {...}, "_values": {...}}，
    返回 _values 以便继续向下遍历。"""
    if isinstance(node, dict) and "_values" in node and "_type" in node:
        return node["_values"]
    return node


def collect_payload_refs(node, found):
    """通用深度遍历：任何 dict 里只要出现 payloadRef 键就收集其 id。
    不对 schema 形状做假设——Xcode 版本间结构差异很大。"""
    if isinstance(node, dict):
        if "payloadRef" in node:
            ref = node["payloadRef"]
            # payloadRef 本身可能是 typed wrapper 或直接含 id
            ref = unwrap_typed(ref)
            rid = ref.get("id") if isinstance(ref, dict) else None
            if isinstance(rid, str) and rid:
                found.append((name_from_container(node) or rid[:12], rid))
        for val in node.values():
            collect_payload_refs(val, found)
    elif isinstance(node, list):
        for item in node:
            collect_payload_refs(item, found)


def strategy_new_api(xcresult):
    """Xcode 16+: xcresulttool get test-results attachments"""
    rc, stdout, stderr = run_tool(
        ["get", "test-results", "attachments", "--path", xcresult])
    if rc != 0:
        print(f"[diag] new-api attachments failed: {stderr.strip()[:300]}",
              file=sys.stderr)
        return []
    try:
        data = json.loads(stdout)
    except json.JSONDecodeError:
        print("[diag] new-api output is not JSON", file=sys.stderr)
        return []
    found = []
    collect_payload_refs(data, found)
    return found, data


def strategy_legacy(xcresult):
    """旧 API: xcresulttool get --legacy --format json，深度遍历。"""
    rc, stdout, stderr = run_tool(
        ["get", "--legacy", "--path", xcresult, "--format", "json"])
    if rc != 0:
        print(f"[diag] legacy get failed: {stderr.strip()[:300]}",
              file=sys.stderr)
        return [], None
    try:
        data = json.loads(stdout)
    except json.JSONDecodeError:
        print("[diag] legacy output is not JSON", file=sys.stderr)
        return [], None
    found = []
    collect_payload_refs(data, found)
    return found, data


def export_one(xcresult, rid, dest):
    """对一个附件 id 依次尝试多种 export 调用形式。"""
    attempts = [
        ["export", "--type", "file", "--id", rid,
         "--path", xcresult, "--output-path", dest],
        ["export", "--legacy", "--type", "file", "--id", rid,
         "--path", xcresult, "--output-path", dest],
    ]
    last_err = ""
    for cmd in attempts:
        rc, _, stderr = run_tool(cmd)
        if rc == 0 and os.path.exists(dest) and os.path.getsize(dest) > 0:
            return True, ""
        last_err = stderr.strip()[:200]
    return False, last_err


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

    diag_dir = os.environ.get("EXTRACT_DIAG_DIR")

    # 策略 1: Xcode 16 新 API
    result1 = strategy_new_api(xcresult)
    if result1:
        found, data = result1
    else:
        found, data = [], None
    print(f"[diag] new-api attachments found: {len(found)}")
    if diag_dir and data is not None:
        os.makedirs(diag_dir, exist_ok=True)
        with open(os.path.join(diag_dir, "new-api-attachments.json"), "w") as f:
            json.dump(data, f, indent=2)  # 完整 dump，体积小

    # 策略 2: legacy 深度遍历（策略 1 没找到时）
    if not found:
        found, data = strategy_legacy(xcresult)
        print(f"[diag] legacy deep-scan attachments found: {len(found)}")
        if diag_dir and data is not None:
            os.makedirs(diag_dir, exist_ok=True)
            with open(os.path.join(diag_dir, "legacy-get.json"), "w") as f:
                json.dump(data, f)

    # 去重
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
        ok, err = export_one(xcresult, rid, dest)
        if ok:
            exported += 1
            print(f"exported: {dest}")
        else:
            print(f"failed to export attachment {name} ({rid}): {err}",
                  file=sys.stderr)

    print(f"done: {exported}/{len(unique)} attachments exported to {outdir}")
    if exported == 0:
        print("no screenshots extracted", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
