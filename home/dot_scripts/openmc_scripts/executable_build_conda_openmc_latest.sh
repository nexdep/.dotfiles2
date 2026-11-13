#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# OpenMC Development Environment Setup Script
# -----------------------------------------------------------------------------
# This script:
# 1. Creates a fresh conda environment with required dependencies
# 2. Clones the selected OpenMC repository branch
# 3. Creates a workspace at $PWD/$ENV_NAME and clones OpenMC into it
# 4. Optionally downloads OpenMC nuclear data into that workspace
# 5. If downloaded, sets its paths only in this conda environment
# 6. Builds and installs OpenMC from source into the conda environment
# 7. Installs Python bindings + testing extras
# 8. Verifies the installation
# Edit the Configuration section below to choose build options.
# -----------------------------------------------------------------------------

set -euo pipefail

# ---------------------------
# Configuration
# ---------------------------
ENV_NAME="openmc-dev-latest" # Name of the conda environment
GH_PROFILE="openmc-dev"
OPENMC_BRANCH="develop"
PY_VER="3.14"
DOWNLOAD_NUCLEAR_DATA=false
BUILD_XDG=false # Set false to skip MOAB, DAGMC, and XDG
MOAB_BRANCH="5.5.1"
DAGMC_BRANCH="develop"
XDG_BRANCH="main"
BUILD_JOBS="$(nproc)" # Replace with a number to limit parallel compilation

case "$BUILD_XDG" in
  true|false) ;;
  *) echo "BUILD_XDG must be true or false" >&2; exit 1 ;;
esac

# Keep the repository, build tree, and optional nuclear data together.
ROOT_DIR="$PWD/$ENV_NAME"
mkdir -p "$ROOT_DIR"

# ---------------------------
# Create conda environment
# ---------------------------
echo "Creating conda environment: $ENV_NAME"

geometry_packages=()
if [[ "$BUILD_XDG" == true ]]; then
  geometry_packages+=("hdf5=*=nompi_*" "libnetcdf=*=nompi_*" "embree>=3.6.1,<5" eigen pkg-config)
fi

conda create -y -n "$ENV_NAME" \
  python="$PY_VER" \
  'cmake>=3.22,<4' make git compilers hdf5 pip numba wget curl \
  "${geometry_packages[@]}" \
  -c conda-forge

# ---------------------------
# Activate environment
# ---------------------------
# shellcheck disable=SC1091
source "$(conda info --base)/etc/profile.d/conda.sh"
conda activate "$ENV_NAME"

echo "Activated environment: $ENV_NAME"

# ---------------------------
# Clone OpenMC repository
# ---------------------------
echo "Cloning OpenMC ($OPENMC_BRANCH branch)"

git clone --recurse-submodules \
  --branch "$OPENMC_BRANCH" \
  "https://github.com/$GH_PROFILE/openmc.git" \
  "$ROOT_DIR/openmc"

cd "$ROOT_DIR/openmc"

git checkout "$OPENMC_BRANCH"
git submodule update --init --recursive

# ---------------------------
# Optionally download nuclear data locally
# ---------------------------
if [[ "$DOWNLOAD_NUCLEAR_DATA" == true ]]; then
  echo "Downloading OpenMC nuclear data into: $ROOT_DIR"

  HOME="$ROOT_DIR" bash tools/ci/download-xs.sh

  # Paths created by tools/ci/download-xs.sh when HOME is overridden
  NNDC_XS="$ROOT_DIR/nndc_hdf5/cross_sections.xml"
  ENDF_DATA="$ROOT_DIR/endf-b-vii.1"

  # Sanity checks
  test -f "$NNDC_XS"
  test -d "$ENDF_DATA"

  # Set data paths only in this conda environment.
  echo "Setting conda environment variables"

  conda env config vars set \
    XS_NNDC="$NNDC_XS" \
    OPENMC_ENDF_DATA="$ENDF_DATA"

  # Reload environment so variables take effect in this shell.
  conda deactivate
  conda activate "$ENV_NAME"

  echo "XS_NNDC=$XS_NNDC"
  echo "OPENMC_ENDF_DATA=$OPENMC_ENDF_DATA"
else
  echo "Skipping OpenMC nuclear data download (set DOWNLOAD_NUCLEAR_DATA=true in this script to enable it)"
fi

# ---------------------------
# Build optional geometry libraries in the active conda environment
# Adapted from tools/ci/gha-build-moab.sh, gha-install-dagmc.sh,
# and gha-install-xdg.sh. XDG uses the MOAB backend without libMesh/MPI.
# ---------------------------
if [[ "$BUILD_XDG" == true ]]; then
  GEOMETRY_DIR="$ROOT_DIR/geometry"
  mkdir -p "$GEOMETRY_DIR"
  geometry_cmake_args=(
    -DCMAKE_BUILD_TYPE=RelWithDebInfo
    -DCMAKE_INSTALL_PREFIX="$CONDA_PREFIX"
    -DCMAKE_PREFIX_PATH="$CONDA_PREFIX"
    -DCMAKE_INSTALL_LIBDIR=lib
    -DCMAKE_INSTALL_RPATH="$CONDA_PREFIX/lib"
    -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=ON
  )

  echo "Building MOAB ($MOAB_BRANCH)"
  git clone --branch "$MOAB_BRANCH" \
    https://bitbucket.org/fathomteam/moab/ "$GEOMETRY_DIR/moab"
  cmake -S "$GEOMETRY_DIR/moab" -B "$GEOMETRY_DIR/moab-build" \
    "${geometry_cmake_args[@]}" \
    -DENABLE_HDF5=ON \
    -DENABLE_NETCDF=ON \
    -DNETCDF_ROOT="$CONDA_PREFIX" \
    -DBUILD_SHARED_LIBS=ON \
    -DENABLE_MPI=OFF \
    -DENABLE_FORTRAN=OFF
  cmake --build "$GEOMETRY_DIR/moab-build" --parallel "$BUILD_JOBS"
  cmake --install "$GEOMETRY_DIR/moab-build"

  echo "Building DAGMC ($DAGMC_BRANCH)"
  git clone --branch "$DAGMC_BRANCH" \
    https://github.com/svalinn/dagmc "$GEOMETRY_DIR/dagmc"
  cmake -S "$GEOMETRY_DIR/dagmc" -B "$GEOMETRY_DIR/dagmc-build" \
    "${geometry_cmake_args[@]}" \
    -DBUILD_TALLY=ON \
    -DBUILD_STATIC_LIBS=OFF \
    -DEIGEN3_INCLUDE_DIRS="$CONDA_PREFIX/include/eigen3" \
    -DMOAB_DIR="$CONDA_PREFIX"
  cmake --build "$GEOMETRY_DIR/dagmc-build" --parallel "$BUILD_JOBS"
  cmake --install "$GEOMETRY_DIR/dagmc-build"

  echo "Building XDG ($XDG_BRANCH)"
  git clone --branch "$XDG_BRANCH" --recurse-submodules \
    https://github.com/xdg-org/xdg.git "$GEOMETRY_DIR/xdg"
  cmake -S "$GEOMETRY_DIR/xdg" -B "$GEOMETRY_DIR/xdg-build" \
    "${geometry_cmake_args[@]}" \
    -DXDG_BUILD_TESTS=OFF \
    -DXDG_BUILD_TOOLS=ON \
    -DXDG_BUILD_EXAMPLES=OFF \
    -DXDG_ENABLE_MOAB=ON \
    -DXDG_ENABLE_LIBMESH=OFF \
    -DXDG_LINK_MPI=OFF \
    -DXDG_ENABLE_EMBREE=ON \
    -DMOAB_DIR="$CONDA_PREFIX"
  cmake --build "$GEOMETRY_DIR/xdg-build" --parallel "$BUILD_JOBS"
  cmake --install "$GEOMETRY_DIR/xdg-build"
fi

# ---------------------------
# Build OpenMC
# ---------------------------
echo "Building OpenMC"

mkdir -p build
cd build

cmake -DCMAKE_INSTALL_PREFIX="$CONDA_PREFIX" \
  -DCMAKE_PREFIX_PATH="$CONDA_PREFIX" \
  -DOPENMC_ENABLE_STRICT_FP=on \
  -DOPENMC_USE_DAGMC="$BUILD_XDG" \
  -DOPENMC_USE_XDG="$BUILD_XDG" ..

make -j"$BUILD_JOBS"
make install

# ---------------------------
# Install Python bindings
# ---------------------------
cd ..

echo "Installing Python package (editable mode with tests)"

pip install -e '.[test]'
conda install -y -c conda-forge pyside6 matplotlib njoy2016
python -m pip install --no-deps openmc-plotter
python -m pip install neutronics_material_maker



# ---------------------------
# Verification
# ---------------------------
echo "Verifying installation"

python - <<EOF
import os
import openmc
import numba

print("openmc:", openmc.__version__)
print("numba:", numba.__version__)
print("XS_NNDC:", os.environ.get("XS_NNDC"))
print("OPENMC_ENDF_DATA:", os.environ.get("OPENMC_ENDF_DATA"))
EOF

echo "OpenMC executable location:"
which openmc

echo "Setup complete!"
