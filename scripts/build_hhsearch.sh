#!/usr/bin/env bash
set -euo pipefail

OUT="${1:-src/colabfold_binaries/bin}"
HHSUITE_VERSION="${HHSUITE_VERSION:-3.3.0}"
HHSUITE_COMMIT="${HHSUITE_COMMIT:-47a835a6329e8041741160c1196bc82d718d56e0}"
HH_SIMD="${HH_SIMD:--DHAVE_AVX2=1}"
OMP_VERSION="${OMP_VERSION:-20.1.7}"
OMP_CMAKE_SHA256="${OMP_CMAKE_SHA256:-afdab526c9b337a4eacbb401685beb98a18fb576037ecfaa93171d4c644fe791}"
OMP_SRC_SHA256="${OMP_SRC_SHA256:-7d90b938728882dbfc332b37517c126bae35f2eaa4612e9b2999bf554a033b50}"
NPROC="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"

here="$(pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

verify_sha256() {
  [ -n "$2" ] || return 0
  local got
  if command -v sha256sum >/dev/null 2>&1; then
    got="$(sha256sum "$1" | cut -d' ' -f1)"
  else
    got="$(shasum -a 256 "$1" | cut -d' ' -f1)"
  fi
  if [ "$got" != "$2" ]; then
    echo "!! sha256 mismatch for $1: got $got, want $2" >&2
    exit 1
  fi
}

git clone --branch "v${HHSUITE_VERSION}" --depth 1 --recursive https://github.com/soedinglab/hh-suite.git "$work/hh"
head="$(git -C "$work/hh" rev-parse HEAD)"
if [ -n "$HHSUITE_COMMIT" ] && [ "$head" != "$HHSUITE_COMMIT" ]; then
  echo "!! hh-suite HEAD $head != pinned $HHSUITE_COMMIT" >&2
  exit 1
fi

EXTRA=()
if [ "$(uname -s)" = "Darwin" ]; then
  case "$(uname -m)" in
    arm64|aarch64)
      OSX_ARCH=arm64
      LIBOMP_ARCH=aarch64
      ;;
    *)
      OSX_ARCH=x86_64
      LIBOMP_ARCH=x86_64
      ;;
  esac
  base="https://github.com/llvm/llvm-project/releases/download/llvmorg-${OMP_VERSION}"
  (
    cd "$work"
    curl -fsSL "$base/cmake-${OMP_VERSION}.src.tar.xz" -o cmake.tar.xz
    verify_sha256 cmake.tar.xz "$OMP_CMAKE_SHA256"
    tar xJf cmake.tar.xz
    curl -fsSL "$base/openmp-${OMP_VERSION}.src.tar.xz" -o openmp.tar.xz
    verify_sha256 openmp.tar.xz "$OMP_SRC_SHA256"
    tar xJf openmp.tar.xz
    mv "cmake-${OMP_VERSION}.src" cmake
    cd "openmp-${OMP_VERSION}.src"
    cmake -B build -DLIBOMP_ENABLE_SHARED=OFF -DLIBOMP_INSTALL_ALIASES=OFF \
      -DLIBOMP_ARCH="$LIBOMP_ARCH" -DCMAKE_OSX_ARCHITECTURES="$OSX_ARCH" \
      -DCMAKE_C_FLAGS="-arch $OSX_ARCH" -DCMAKE_CXX_FLAGS="-arch $OSX_ARCH" -DLIBOMP_ASMFLAGS="-arch $OSX_ARCH"
    cmake --build build -j "$NPROC"
  )
  LIBOMP="$work/openmp-${OMP_VERSION}.src/build/runtime/src"
  if [ ! -f "$LIBOMP/libomp.a" ]; then
    echo "!! libomp.a missing" >&2
    exit 1
  fi
  EXTRA+=(
    -DBUILD_SHARED_LIBS=OFF -DCMAKE_FIND_LIBRARY_SUFFIXES=.a
    "-DCMAKE_OSX_ARCHITECTURES=$OSX_ARCH"
    "-DCMAKE_C_FLAGS=-arch $OSX_ARCH ${CXX_EXTRA:-}"
    "-DCMAKE_CXX_FLAGS=-arch $OSX_ARCH ${CXX_EXTRA:-}"
    "-DOpenMP_C_FLAGS=-Xpreprocessor -fopenmp -I$LIBOMP" -DOpenMP_C_LIB_NAMES=omp
    "-DOpenMP_CXX_FLAGS=-Xpreprocessor -fopenmp -I$LIBOMP" -DOpenMP_CXX_LIB_NAMES=omp
    "-DOpenMP_omp_LIBRARY=$LIBOMP/libomp.a"
  )
else
  EXTRA+=(
    "-DCMAKE_EXE_LINKER_FLAGS=-static-libgcc -static-libstdc++"
    "-DCMAKE_CXX_STANDARD_LIBRARIES=-Wl,--as-needed -l:libgomp.a -ldl -lpthread"
    "-DCMAKE_CXX_FLAGS=${CXX_EXTRA:-}"
  )
fi

cd "$work/hh"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release ${HH_SIMD} -DCMAKE_POLICY_VERSION_MINIMUM=3.5 ${EXTRA[@]+"${EXTRA[@]}"}
cmake --build build --target hhsearch -j "$NPROC"

BIN="$(find build -type f -name hhsearch -perm -u+x | head -n1)"
if [ -z "${BIN:-}" ]; then
  echo "!! hhsearch not built" >&2
  exit 1
fi
mkdir -p "$here/$OUT"
out="$here/$OUT/hhsearch"
cp "$BIN" "$out"
strip "$out" 2>/dev/null || true

if [ "$(uname -s)" = "Darwin" ]; then
  if otool -L "$out" | tail -n +2 | grep -vqE 'lib(System\.B|z|bz2|c\+\+|objc)\.'; then
    echo "!! non-system dylib in hhsearch" >&2
    otool -L "$out" >&2
    exit 1
  fi
else
  if ldd "$out" | grep -qE 'libgomp|libstdc\+\+|libgcc_s'; then
    echo "!! dynamic libgomp/libstdc++/libgcc_s in hhsearch" >&2
    ldd "$out" >&2
    exit 1
  fi
fi
