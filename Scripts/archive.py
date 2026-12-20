"""Package an explicit allowlist. Exclude machine-specific files and signing keys."""
import os
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

os.chdir(Path(__file__).resolve().parents[1])
patterns = [
    ".gitignore", "кпт.sln", "LICENSE", "README.md", "SECURITY.md", "Docs/*.png",
    "daisy.xcodeproj/project.pbxproj", "App/*.swift", "App/Assets.xcassets/**/Contents.json",
    "App/Assets.xcassets/AppIcon.appiconset/*.png", "Scripts/*.swift", "Scripts/*.sh", "Scripts/archive.py",
    "Tests/*.swift", "Tests/*.cjs", "Tests/Interop/*.cs", "Tests/Interop/*.csproj", "Tests/Interop/*.java",
    "Windows/*.cs", "Windows/*.csproj", "Windows/*.ico", "Windows/WebView2-*.txt",
    "Android/*.java", "Android/AndroidManifest.xml", "Android/res/drawable/*.png",
    "Client/index.html", "Client/style.css", "Client/app.js", "Client/data.js",
    "Client/cat.png", "Client/daisy.png"
]
files = sorted({file for pat in patterns for file in Path(".").glob(pat)})
for file in files:
    assert not file.is_symlink() and file.is_file()
    assert file.suffix not in (".jks", ".key", ".epub", ".pem", ".keystore")
    assert not file.name.startswith("journal.")
    assert os.fsencode(Path.home()) not in file.read_bytes(), file
with ZipFile("daisy-source.zip","w",ZIP_DEFLATED) as z:
    for file in files:
        z.write(file, "daisy/"+str(file))
with ZipFile("daisy-source.zip") as z:
    assert z.testzip() is None
    print(len(z.namelist()), "files in source archive")
