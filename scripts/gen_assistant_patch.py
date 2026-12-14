#!/usr/bin/env python3
"""Generate patches/0005-*.patch: build the page AI assistant extension
(extensions/page-assistant/) into the Android browser.

The extension files are embedded as C++ data. On startup the browser writes
them to <profile>/ExtensiveAssistant and loads them like an unpacked
extension (same mechanism as --load-extension), so the assistant is always
installed and updated together with the app.

Re-run after changing extensions/page-assistant/ or bumping Chromium:
  scripts/gen_assistant_patch.py [chromium_version]
"""
import pathlib
import subprocess
import sys
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
EXT = ROOT / "extensions" / "page-assistant"
PATCH_NAME = "0005-Build-in-the-page-AI-assistant-extension.patch"
ES = "chrome/browser/extensions/extension_service.cc"
GN = "chrome/browser/extensions/BUILD.gn"
H = "chrome/browser/extensions/extensive_assistant.h"
CC = "chrome/browser/extensions/extensive_assistant.cc"
LICENSE = ("// Copyright 2026 The ExtensiveChrome Authors\n"
           "// Use of this source code is governed by a BSD-style license that can be\n"
           "// found in the LICENSE file.\n")


def fetch(ref, path):
    url = f"https://raw.githubusercontent.com/chromium/chromium/{ref}/{path}"
    with urllib.request.urlopen(url, timeout=60) as r:
        return r.read().decode()


def cxx_literal(data: bytes) -> str:
    try:
        text = data.decode("utf-8")
        if ")EXTENSIVE\"" not in text and "\0" not in text:
            return f'std::string_view(R"EXTENSIVE({text})EXTENSIVE")'
    except UnicodeDecodeError:
        pass
    # Binary: every byte as \xNN, 32 bytes per line.
    lines = []
    for i in range(0, len(data), 32):
        lines.append('"' + "".join(f"\\x{b:02x}" for b in data[i:i + 32]) + '"')
    return f"std::string_view(\n        " + "\n        ".join(lines) + f",\n        {len(data)})"


def header():
    return LICENSE + """
#ifndef CHROME_BROWSER_EXTENSIONS_EXTENSIVE_ASSISTANT_H_
#define CHROME_BROWSER_EXTENSIONS_EXTENSIVE_ASSISTANT_H_

class Profile;

namespace extensions {

// ExtensiveChrome: writes the built-in page AI assistant extension to the
// profile directory and loads it as an unpacked extension.
void LoadExtensiveAssistant(Profile* profile);

}  // namespace extensions

#endif  // CHROME_BROWSER_EXTENSIONS_EXTENSIVE_ASSISTANT_H_
"""


def source():
    files = sorted(p for p in EXT.rglob("*") if p.is_file())
    entries = []
    for p in files:
        rel = p.relative_to(EXT).as_posix()
        entries.append(f'    {{"{rel}",\n     {cxx_literal(p.read_bytes())}}},')
    return LICENSE + """
#include "chrome/browser/extensions/extensive_assistant.h"

#include <string_view>

#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/memory/weak_ptr.h"
#include "base/task/thread_pool.h"
#include "chrome/browser/profiles/profile.h"
#include "extensions/browser/unpacked_installer.h"

namespace extensions {

namespace {

struct AssistantFile {
  const char* path;
  std::string_view data;
};

// Generated from extensions/page-assistant/ by scripts/gen_assistant_patch.py.
const AssistantFile kAssistantFiles[] = {
""" + "\n".join(entries) + """
};

bool WriteAssistantFiles(const base::FilePath& dir) {
  base::DeletePathRecursively(dir);
  for (const AssistantFile& file : kAssistantFiles) {
    const base::FilePath path = dir.AppendASCII(file.path);
    if (!base::CreateDirectory(path.DirName()) ||
        !base::WriteFile(path, file.data)) {
      return false;
    }
  }
  return true;
}

void OnAssistantFilesWritten(base::WeakPtr<Profile> profile,
                             const base::FilePath& dir,
                             bool success) {
  if (!success) {
    LOG(ERROR) << "ExtensiveChrome: could not write the AI assistant to "
               << dir;
    return;
  }
  if (!profile) {
    return;
  }
  UnpackedInstaller::Create(profile.get())->Load(dir);
}

}  // namespace

void LoadExtensiveAssistant(Profile* profile) {
  const base::FilePath dir =
      profile->GetPath().AppendASCII("ExtensiveAssistant");
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE,
      {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
       base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
      base::BindOnce(&WriteAssistantFiles, dir),
      base::BindOnce(&OnAssistantFilesWritten, profile->GetWeakPtr(), dir));
}

}  // namespace extensions
"""


def replace_once(text, old, new, what):
    if text.count(old) != 1:
        sys.exit(f"{what}: expected exactly one match")
    return text.replace(old, new)


def main():
    ref = sys.argv[1] if len(sys.argv) > 1 else (ROOT / "config" / "chromium_version").read_text().strip()
    with tempfile.TemporaryDirectory() as tmp:
        t = pathlib.Path(tmp)
        git = lambda *a: subprocess.run(["git", *a], cwd=t, check=True, capture_output=True)
        git("init", "-q")
        for f in (ES, GN):
            (t / f).parent.mkdir(parents=True, exist_ok=True)
            (t / f).write_text(fetch(ref, f))
        git("add", "-A")
        git("-c", "user.name=x", "-c", "user.email=x@x", "commit", "-qm", "base")

        es = (t / ES).read_text()
        es = replace_once(es, '#include "chrome/browser/extensions/installed_loader.h"\n',
                          '#include "chrome/browser/extensions/extensive_assistant.h"\n'
                          '#include "chrome/browser/extensions/installed_loader.h"\n', ES)
        es = replace_once(es, """  if (load_command_line_extensions) {
    LoadExtensionsFromCommandLineFlag(switches::kLoadExtension);
  }
""", """  if (load_command_line_extensions) {
    LoadExtensionsFromCommandLineFlag(switches::kLoadExtension);
  }
#if BUILDFLAG(IS_ANDROID)
  // ExtensiveChrome: built-in page AI assistant (Gemini).
  LoadExtensiveAssistant(profile_);
#endif
""", ES)
        (t / ES).write_text(es)
        gn = (t / GN).read_text()
        gn = replace_once(gn, '    "extension_service.h",\n',
                          '    "extension_service.h",\n    "extensive_assistant.cc",\n    "extensive_assistant.h",\n', GN)
        (t / GN).write_text(gn)
        (t / H).write_text(header())
        (t / CC).write_text(source())
        git("add", "-A")
        msg = """Build in the page AI assistant extension

ExtensiveChrome's equivalent of "Gemini in Chrome": a side panel that reads
the current page and answers questions about it with Gemini. Upstream's
Gemini in Chrome needs Chrome sign-in and Google account eligibility,
which a Chromium build does not have.

The extension (extensions/page-assistant in the ExtensiveChrome repo) is
embedded as data, written to <profile>/ExtensiveAssistant at startup and
loaded like --load-extension, so it is always present and updated with the
app. Generated by scripts/gen_assistant_patch.py.
"""
        subprocess.run(["git", "-c", "user.name=ExtensiveChrome", "-c", "user.email=noreply@example.invalid",
                        "commit", "-qF", "-"], cwd=t, input=msg.encode(), check=True)
        out = subprocess.run(["git", "format-patch", "-1", "-U1", "--zero-commit", "--no-signature", "--stdout"],
                             cwd=t, check=True, capture_output=True).stdout
        (ROOT / "patches" / PATCH_NAME).write_bytes(out)
    series = (ROOT / "patches" / "series").read_text().splitlines()
    if PATCH_NAME not in series:
        series.append(PATCH_NAME)
        (ROOT / "patches" / "series").write_text("\n".join(series) + "\n")
    print("wrote patches/" + PATCH_NAME)


if __name__ == "__main__":
    main()
