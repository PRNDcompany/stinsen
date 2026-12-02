"""Generate the UV3b-C2-S4d comparison host outside the tracked tree.

Copies the customer lib files the test needs (archive copy of gitlink 2c7993fc, `.local/uv3b/c1c/lib`)
into one test module, with S4dHostStubs.swift and CustomerPopOutsideDismissalTests.swift. The only
transform is deleting `import PrndUILibrary` lines (everything compiles into one module). The new
core column defines C4A_NEW_CORE. No other source is edited; the new core needs no lib patch for
these files (the G1 patches touch other lib files).

Usage: prepare_s4d_host.py <lib dir> <stinsen package dir> <empty output dir> [--new-core] [--skip-xcodegen]
Writes <output>/source-map.tsv and the UV3S4dHost project.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess

P = "PrndUISystem/Sources/PrndUILibrary/"
H = "HeydealerUISystem/Sources/HeydealerUILibrary/"
HOSTING = P + "UIKit/ViewController/PrndHostingController/"
HIDDEN_NAV = P + "UIKit/ViewController/HiddenNavigation/"
SOURCES = (
    HOSTING + "PrndHostingController.swift", HOSTING + "PRNDHostingContext.swift",
    HOSTING + "PrndHostingDelegate.swift",
    P + "SwiftUI/EnvironmentValues/DismissModeKey.swift",
    H + "SwiftUI/ViewModifier/InteractiveDismiss/InteractiveDismissActionKey.swift",
    HIDDEN_NAV + "HiddenNavigationView.swift", HIDDEN_NAV + "HiddenNavigationRepresentable.swift",
    HIDDEN_NAV + "HiddenNavigationController.swift",
    P + "SwiftUI/Controller/PRNDController.swift",
    P + "SwiftUI/Controller/EnvironmentValues+PRNDController.swift",
    P + "SwiftUI/Navigation/NavigationContext.swift",
    P + "SwiftUI/Navigation/NavigationContextModifier.swift",
    H + "Coordinator/PresentationType/AnyPresentationType+Push.swift",
)
ALLOWED_IMPORTS = {"SwiftUI", "UIKit", "Combine", "Foundation", "Stinsen"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lib", type=Path)
    parser.add_argument("stinsen", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--new-core", action="store_true")
    parser.add_argument("--skip-xcodegen", action="store_true")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if any(output.iterdir()):
        parser.error("output directory must be empty")
    here = Path(__file__).resolve().parent
    tests = output / "Tests"
    tests.mkdir()
    rows = ["lib_path\tsha256_original\tcopy_path\ttransform"]
    for path in SOURCES:
        original = (args.lib / path).read_text()
        text = original.replace("import PrndUILibrary\n", "")
        for module in re.findall(r"^import (\w+)", text, re.M):
            assert module in ALLOWED_IMPORTS, f"{path} imports {module}"
        name = Path(path).name
        assert not (tests / name).exists(), f"duplicate file name {name}"
        (tests / name).write_text(text)
        note = "import PrndUILibrary removed" if text != original else "-"
        rows.append(f"{path}\t{hashlib.sha256(original.encode()).hexdigest()}\tTests/{name}\t{note}")
    (output / "source-map.tsv").write_text("\n".join(rows) + "\n")
    shutil.copy(here / "S4dHostStubs.swift", tests)
    shutil.copy(here.parent / "CustomerPopOutsideDismissalTests.swift", tests)
    app = output / "App"
    app.mkdir()
    (app / "UV3S4dHostApp.swift").write_text(
        'import SwiftUI\n\n@main\nstruct UV3S4dHostApp: App {\n'
        '    var body: some Scene {\n        WindowGroup { Text("UV3 S4d host") }\n    }\n}\n'
    )
    name = "UV3S4dHost"
    settings = {"GENERATE_INFOPLIST_FILE": "YES", "CODE_SIGNING_ALLOWED": "NO", "SWIFT_VERSION": "5.0",
                "INFOPLIST_KEY_UILaunchScreen_Generation": "YES"}

    def target(kind, sources, dependencies, extra_settings):
        return {"type": kind, "platform": "iOS", "deploymentTarget": "17.0", "sources": [sources],
                "dependencies": dependencies, "settings": {"base": {**settings, **extra_settings}}}

    test_settings = {"TEST_HOST": f"$(BUILT_PRODUCTS_DIR)/{name}.app/{name}", "BUNDLE_LOADER": "$(TEST_HOST)"}
    if args.new_core:
        test_settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "$(inherited) C4A_NEW_CORE"
    package = {"package": "Stinsen"}
    spec = {"name": name, "options": {"bundleIdPrefix": "com.stinsen.uv3"},
            "packages": {"Stinsen": {"path": str(args.stinsen.resolve())}},
            "targets": {
                name: target("application", "App", [package], {}),
                name + "Tests": target("bundle.unit-test", "Tests", [{"target": name}, package], test_settings),
            }}
    spec_file = output / "project.json"
    spec_file.write_text(json.dumps(spec, indent=2) + "\n")
    if not args.skip_xcodegen:
        subprocess.run(["xcodegen", "generate", "--spec", str(spec_file)], check=True)


if __name__ == "__main__":
    main()
