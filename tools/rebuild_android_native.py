"""Rebuild ReceiptTamer's 64-bit Android prebuilts on Windows, outside the source tree."""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import urllib.request
from zipfile import ZipFile


RAPID = "https://github.com/RapidAI/RapidOcrAndroidOnnx/releases/download/1.3.0"
AAR = "OcrLibrary-1.3.0-release.aar"
PROJECT = "Project_RapidOcrAndroidOnnx-1.3.0"
INPUTS = {
    "MNN-3.4.1.tar.gz": (
        "https://codeload.github.com/alibaba/MNN/tar.gz/refs/tags/3.4.1",
        "a3955b45a81e27d825b9976fc90bff16e06f84a88d41be4760ee84d9f3c8a3b2",
    ),
    "v1.14.0.tar.gz": (
        "https://github.com/ARM-software/kleidiai/archive/refs/tags/v1.14.0.tar.gz",
        "cac8dc17da59340229eee56dc78f692dfc7b7154fe00a9cc05b7a3e36935f021",
    ),
    "ocr.7z": (
        f"{RAPID}/{PROJECT}.7z",
        "ff876ae6cab96225cdbe0eb0b95d0e974f9b3c78d1035036802ec15685757e6a",
    ),
    "ort-1.23.2.aar": (
        "https://repo.maven.apache.org/maven2/com/microsoft/onnxruntime/"
        "onnxruntime-android/1.23.2/onnxruntime-android-1.23.2.aar",
        "82048d1f462218adae4ba76477089ab0ba76093d84f733540066db1a8ba6b827",
    ),
    AAR: (
        f"{RAPID}/{AAR}",
        "735efdaeb7e43591eeabbb52d34064dea68aa0fcfc4554d04a0bfe44334e6e18",
    ),
}


def fetch_inputs():
    for name, (url, expected) in INPUTS.items():
        archive = Path(name)
        source = archive
        if not archive.exists():
            source = archive.with_suffix(".part")
            with urllib.request.urlopen(url, timeout=120) as response, source.open("wb") as stream:
                shutil.copyfileobj(response, stream)
        digest = hashlib.sha256()
        with source.open("rb") as stream:
            while chunk := stream.read(1024 * 1024):
                digest.update(chunk)
        if digest.hexdigest() != expected:
            raise ValueError(f"Unexpected SHA-256 for {source}")
        if source != archive:
            source.replace(archive)


def rebuild(sdk, jobs):
    ndk = sdk / "ndk/28.2.13676358"
    llvm = ndk / "toolchains/llvm/prebuilt/windows-x86_64"
    cmake = sdk / "cmake/3.22.1/bin"
    output = Path("out")
    arm = output / "arm64-v8a"
    arm.mkdir(parents=True, exist_ok=True)

    def run(*command):
        subprocess.run(command, check=True)

    def check_alignment(lib):
        headers = subprocess.check_output([llvm / "bin/llvm-readelf.exe", "-lW", lib], text=True)
        loads = [int(row.split()[-1], 16) for row in headers.splitlines() if row.lstrip().startswith("LOAD ")]
        if not loads or min(loads) < 16384:
            raise ValueError(f"Not 16 KB aligned: {lib}")

    def build(src, dest, abi, stl, *flags):
        prefix = f'"-ffile-prefix-map={Path.cwd().as_posix()}=."'
        run(cmake / "cmake.exe", "-S", src, "-B", dest, "-G", "Ninja",
            f"-DCMAKE_MAKE_PROGRAM={cmake / 'ninja.exe'}",
            f"-DCMAKE_TOOLCHAIN_FILE={ndk / 'build/cmake/android.toolchain.cmake'}",
            "-DCMAKE_BUILD_TYPE=Release", "-DANDROID_PLATFORM=android-24",
            f"-DANDROID_ABI={abi}", f"-DANDROID_STL=c++_{stl}",
            "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON", f"-DCMAKE_CXX_FLAGS:STRING={prefix}",
            *([f"-DCMAKE_C_FLAGS:STRING={prefix}"] if stl == "shared" else []), *flags)
        run(cmake / "cmake.exe", "--build", dest, "--parallel", str(jobs))

    run("tar.exe", "-xf", "MNN-3.4.1.tar.gz")
    deps = Path("mnn64/_deps")
    deps.mkdir(parents=True, exist_ok=True)
    run("tar.exe", "-xf", "v1.14.0.tar.gz", "-C", deps)
    build("MNN-3.4.1", "mnn64", "arm64-v8a", "shared",
          f"-DKLEIDIAI_SRC_DIR={(deps / 'kleidiai-1.14.0').resolve().as_posix()}",
          "-DMNN_BUILD_FOR_ANDROID_COMMAND=ON", "-DMNN_JNI=ON", "-DMNN_BUILD_LLM=ON",
          "-DMNN_BUILD_LLM_OMNI=ON", "-DMNN_LLM_BUILD_DEMO=OFF", "-DMNN_BUILD_TOOLS=OFF",
          "-DMNN_OPENCL=ON", "-DMNN_VULKAN=ON", "-DMNN_USE_LOGCAT=ON", "-DMNN_SEP_BUILD=ON",
          "-DMNN_BUILD_SHARED_LIBS=ON", "-DMNN_ARM82=ON", "-DMNN_USE_SSE=OFF",
          "-DMNN_BUILD_BENCHMARK=OFF", "-DMNN_BUILD_TEST=OFF")
    for lib in ("libMNN", "libllm", "libMNN_CL", "libMNN_Express", "libMNN_Vulkan",
                "tools/audio/libMNNAudio", "tools/cv/libMNNOpenCV", "source/jni/libmnncore"):
        shutil.copyfile(f"mnn64/{lib}.so", arm / (Path(lib).name + ".so"))
    strip = llvm / "bin/llvm-strip.exe"
    run(strip, "--strip-unneeded", llvm / "sysroot/usr/lib/aarch64-linux-android/libc++_shared.so",
        "-o", arm / "libc++_shared.so")
    for lib in arm.glob("*.so"):
        check_alignment(lib)

    # Keep RapidOCR's Java classes, assets and 32-bit libraries byte-for-byte intact.
    run("tar.exe", "-xf", "ocr.7z", f"{PROJECT}/OcrLibrary/src")
    src = Path(PROJECT) / "OcrLibrary/src/main"
    replacements = {}
    with ZipFile("ort-1.23.2.aar") as ort:
        for abi in ("arm64-v8a", "x86_64"):
            runtime = src / f"onnxruntime-shared/{abi}/lib/libonnxruntime.so"
            runtime.write_bytes(ort.read(f"jni/{abi}/{runtime.name}"))
            build(src / "cpp", f"ocr-{abi}", abi, "static", "-DCMAKE_CXX_STANDARD=17")
            ocr = Path(f"ocr-{abi}/libRapidOcr.so")
            run(strip, "--strip-unneeded", ocr)
            for lib in (runtime, ocr):
                check_alignment(lib)
                replacements[f"jni/{abi}/{lib.name}"] = lib
    with ZipFile(AAR) as original, ZipFile(output / AAR, "w") as rebuilt:
        if not replacements.keys() <= set(original.namelist()):
            raise ValueError("Unexpected RapidOCR AAR layout")
        for member in original.infolist():
            lib = replacements.get(member.filename)
            rebuilt.writestr(member, lib.read_bytes() if lib else original.read(member))
    print(f"Verified 16 KB alignment. Review outputs in {output.resolve()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work-dir", type=Path, default=Path("build/android-native"))
    parser.add_argument("--jobs", type=int, default=6)
    args = parser.parse_args()
    sdk_root = Path(os.environ["ANDROID_HOME"]).resolve()
    args.work_dir.mkdir(parents=True, exist_ok=True)
    os.chdir(args.work_dir)
    fetch_inputs()
    rebuild(sdk_root, args.jobs)
