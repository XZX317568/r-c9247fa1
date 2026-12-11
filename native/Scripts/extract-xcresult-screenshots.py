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

    # 递归引用追踪：xcresult 的 legacy JSON 是多级引用结构——
    #   根 ActionTestPlanRunSummaries(testsRef)
    #     -> ActionTestMetadata(summaryRef)
    #       -> ActionTestSummary(activitySummaries -> attachments -> payloadRef)
    # 因此对每棵树收集 payloadRef 的同时，收集所有 Reference id 并
    # 继续 fetch 未访问过的对象，直到没有新引用为止（带深度上限）。
    root_unwrapped = unwrap(root)
    found = []
    collect_payload_refs(root_unwrapped, found)

    queue = []
    all_refs = []
    find_refs(root_unwrapped, "", all_refs)  # 所有 Reference
    queue.extend(all_refs)
    visited = set()
    depth_guard = 0

    while queue and depth_guard < 40:
        rid = queue.pop(0)
        if rid in visited:
            continue
        visited.add(rid)
        depth_guard += 1
        tree = get_legacy_json(xcresult, rid)
        if tree is None:
            continue
        tree_unwrapped = unwrap(tree)
        if diag_dir:
            safe_id = "".join(c if c.isalnum() else "_" for c in rid[:20])
            with open(os.path.join(diag_dir, f"obj-{safe_id}.json"), "w") as f:
                json.dump(tree_unwrapped, f, indent=1)
        before = len(found)
        collect_payload_refs(tree_unwrapped, found)
        if len(found) > before:
            print(f"[diag] obj {rid[:24]}... yielded {len(found)-before} payloadRef(s)")
        new_refs = []
        find_refs(tree_unwrapped, "", new_refs)
        for r in new_refs:
            if r not in visited:
                queue.append(r)

    print(f"[diag] objects fetched: {len(visited)}, payloadRef attachments found: {len(found)}")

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
