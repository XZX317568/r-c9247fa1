#!/usr/bin/env python3
# extract-xcresult-screenshots.py
#
# 从 xcodebuild test 产生的 .xcresult bundle 里导出全部 XCTAttachment 截图，
# 保存为 PNG 文件。macos runner 自带 python3 与 xcresulttool，无第三方依赖。
#
# 用法:
#   python3 Scripts/extract-xcresult-screenshots.py <result.xcresult> <输出目录>
#
# xcresult legacy JSON 的两层结构（实测 Xcode 16 / xcresulttool 23714）:
#   1. 根对象 ActionsInvocationRecord：附件测试数据不内联，只在
#      actions[].actionResult.testsRef 里给一个 Reference id
#   2. 用 `xcresulttool get --legacy --path X --id <testsRef>` 二次取回
#      ActionTestPlanRunSummaries，里面才有 testableSummaries → tests →
#      activitySummaries → attachments（含 payloadRef）
#   3. legacy schema 里所有原始值都是 typed wrapper：
#      {"_type": {"_name":"String"}, "_value": "..."}，必须解包 _value
#   导出: xcresulttool export --legacy --type file --id <payloadRef id>

import json
import subprocess
import sys
import os


def run_tool(args):
    out = subprocess.run(["xcrun", "xcresulttool"] + args,
                         capture_output=True, text=True)
    return out.returncode, out.stdout, out.stderr


def unwrap(node):
    """legacy typed wrapper 解包：{"_type":..., "_value": X} -> X。
    非 wrapper 节点原样返回。"""
    if isinstance(node, dict):
        if "_value" in node and "_type" in node:
            return node["_value"]
        return {k: unwrap(v) for k, v in node.items()}
    if isinstance(node, list):
        return [unwrap(v) for v in node]
    return node


def find_refs(node, target_type_fragment, found):
    """在**解包后**的树里找 Reference 对象：
    {"id": ..., "targetType": {"name": ...}}，targetType 含指定片段。"""
    if isinstance(node, dict):
        tt = node.get("targetType")
        if isinstance(tt, dict) and isinstance(node.get("id"), str):
            name = tt.get("name") or ""
            if target_type_fragment in name:
                found.append(node["id"])
        for v in node.values():
            find_refs(v, target_type_fragment, found)
    elif isinstance(node, list):
        for item in node:
            find_refs(item, target_type_fragment, found)


def collect_payload_refs(node, found):
    """在解包后的树里收集所有含 payloadRef 的 attachment 对象。"""
    if isinstance(node, dict):
        if "payloadRef" in node:
            ref = node["payloadRef"]
            if isinstance(ref, dict) and isinstance(ref.get("id"), str):
                name = node.get("name") or node.get("filename") or ref["id"][:12]
                found.append((name, ref["id"]))
        for v in node.values():
            collect_payload_refs(v, found)
    elif isinstance(node, list):
        for item in node:
            collect_payload_refs(item, found)


def get_legacy_json(xcresult, obj_id=None):
    cmd = ["get", "--legacy", "--path", xcresult, "--format", "json"]
    if obj_id:
        cmd += ["--id", obj_id]
    rc, stdout, stderr = run_tool(cmd)
    if rc != 0:
        print(f"[diag] legacy get (id={obj_id}) failed: {stderr.strip()[:300]}",
              file=sys.stderr)
        return None
    try:
        return json.loads(stdout)
    except json.JSONDecodeError:
        print(f"[diag] legacy output not json (id={obj_id})", file=sys.stderr)
        return None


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

    # 第一层：根对象，找 testsRef
    root = get_legacy_json(xcresult)
    if root is None:
        print("no screenshots extracted", file=sys.stderr)
        sys.exit(1)
    if diag_dir:
        os.makedirs(diag_dir, exist_ok=True)
        with open(os.path.join(diag_dir, "root-unwrapped.json"), "w") as f:
            json.dump(unwrap(root), f, indent=1)

    root_unwrapped = unwrap(root)
    tests_ref_ids = []
    find_refs(root_unwrapped, "TestPlanRunSummaries", tests_ref_ids)
    print(f"[diag] testsRef ids found: {len(tests_ref_ids)}")

    # 第二层：每个 testsRef 取回完整 test summaries，扫附件
    found = []
    for rid in tests_ref_ids:
        tree = get_legacy_json(xcresult, rid)
        if tree is None:
            continue
        tree_unwrapped = unwrap(tree)
        if diag_dir:
            with open(os.path.join(diag_dir, f"testsref-{rid[:16]}.json"), "w") as f:
                json.dump(tree_unwrapped, f, indent=1)
        collect_payload_refs(tree_unwrapped, found)

    # 兜底：根对象本身也扫一遍（某些 Xcode 版本附件可能在浅层）
    collect_payload_refs(root_unwrapped, found)
    print(f"[diag] payloadRef attachments found: {len(found)}")

    # 去重
    seen = set()
    unique = []
    for name, rid in found:
        if rid not in seen:
            seen.add(rid)
            unique.append((name, rid))

    exported = 0
    for name, rid in unique:
        safe = "".join(c if c.isalnum() or c in "-_" else "_" for c in str(name))
        dest = os.path.join(outdir, f"{safe}.png")
        ok = False
        last_err = ""
        for cmd in (
            ["export", "--legacy", "--type", "file", "--id", rid,
             "--path", xcresult, "--output-path", dest],
            ["export", "--type", "file", "--id", rid,
             "--path", xcresult, "--output-path", dest],
        ):
            rc, _, stderr = run_tool(cmd)
            if rc == 0 and os.path.exists(dest) and os.path.getsize(dest) > 0:
                ok = True
                break
            last_err = stderr.strip()[:200]
        if ok:
            exported += 1
            print(f"exported: {dest}")
        else:
            print(f"failed to export attachment {name} ({rid}): {last_err}",
                  file=sys.stderr)

    print(f"done: {exported}/{len(unique)} attachments exported to {outdir}")
    if exported == 0:
        print("no screenshots extracted", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
