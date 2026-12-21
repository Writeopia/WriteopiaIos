#!/usr/bin/env python3
"""Checks the module rules of MODULARIZATION_PLAN.md (§4) on the local Swift packages.

- Core never depends on Editor, Features or Flows; the Editor SDK never depends on Features or
  Flows; features never depend on Flows (only the app does).
- A feature depends on Core and the SDK, plus only the feature-to-feature edges listed in
  ALLOWED_FEATURE_EDGES.
- Only test targets depend on a `*TestSupport` target.
- Every Writeopia module a source file imports is a direct dependency of its target, so the
  manifests say what each module really uses.

Usage: check_module_deps.py [--report]   (--report prints the problems but exits 0)
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PACKAGES = ["Core", "Editor", "Features", "Flows"]

# Feature → features it may use, as in the Compose app (editor → drawing, writing agent; the
# documents list → the editor and the presentation assistant; the side menu → the documents
# list; the workspace list → the workspace assistant). AssistantUI holds the screens both AI
# interviews share (Compose's core/ai_interview), so the two assistants may use it.
ALLOWED_FEATURE_EDGES = {
    "AuthFeature": {"WorkspaceAssistantFeature"},
    "EditorFeature": {"DrawingFeature", "WritingAgentFeature", "PresentationsFeature"},
    "DocumentsFeature": {"EditorFeature", "PresentationsFeature", "PresentationAssistantFeature"},
    "PresentationAssistantFeature": {"AssistantUI"},
    "WorkspaceAssistantFeature": {"AssistantUI"},
    "GlobalShellFeature": {"DocumentsFeature"},
}


def load(package):
    out = subprocess.run(
        ["swift", "package", "dump-package"], cwd=os.path.join(ROOT, "Packages", package),
        check=True, capture_output=True, text=True,
    ).stdout
    return json.loads(out)


def dependencies(target):
    names = []
    for dep in target.get("dependencies", []):
        if "byName" in dep:
            names.append(dep["byName"][0])
        elif "product" in dep:
            names.append(dep["product"][0])
        elif "target" in dep:
            names.append(dep["target"][0])
    return names


def main():
    report_only = "--report" in sys.argv
    owner, targets = {}, {}
    for package in PACKAGES:
        manifest = load(package)
        for target in manifest["targets"]:
            owner[target["name"]] = package
            targets[target["name"]] = target
    problems = []

    for name, target in sorted(targets.items()):
        package = owner[name]
        is_test = target["type"] == "test"
        for dep in dependencies(target):
            dep_package = owner.get(dep)
            if dep_package is None:
                continue  # A system or third-party module.
            if package == "Core" and dep_package != "Core":
                problems.append(f"{name} (Core) depends on {dep} ({dep_package})")
            if package == "Editor" and dep_package in ("Features", "Flows"):
                problems.append(f"{name} (Editor SDK) depends on {dep} ({dep_package})")
            if package == "Features" and dep_package == "Flows":
                problems.append(f"{name} (Features) depends on {dep} (Flows)")
            if dep.endswith("TestSupport") and not is_test:
                problems.append(f"{name} isn't a test target but depends on {dep}")
            if package == "Features" and not is_test and dep_package == "Features":
                if dep not in ALLOWED_FEATURE_EDGES.get(name, set()):
                    problems.append(f"{name} depends on the feature {dep}, which isn't an allowed edge")

        # Imports in the sources must be declared dependencies.
        folder = "Tests" if is_test else "Sources"
        path = os.path.join(ROOT, "Packages", package, folder, target.get("path") or name)
        declared = set(dependencies(target))
        for directory, _, files in os.walk(path):
            for file in files:
                if not file.endswith(".swift"):
                    continue
                source = os.path.join(directory, file)
                with open(source) as handle:
                    for line in handle:
                        match = re.match(r"^\s*(?:@testable\s+)?import\s+(\w+)", line)
                        if not match:
                            continue
                        module = match.group(1)
                        if module in owner and module != name and module not in declared:
                            relative = os.path.relpath(source, ROOT)
                            problems.append(f"{relative} imports {module}, which {name} doesn't declare")

    for problem in problems:
        print(problem)
    print(f"{len(problems)} problem(s) in {len(targets)} targets.")
    return 0 if report_only or not problems else 1


if __name__ == "__main__":
    sys.exit(main())
