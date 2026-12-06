#!/usr/bin/env bash
# Local Linux build for DoLModLoaderBuild.
#
# Equivalent local flow of .github/workflows/Build-Html-Package.yml:
#   1. update/clone DOL, ModLoader and all recursive ModLoader submodules
#   2. clone/update SC2 and GameOriginalImagePack
#   3. build ModLoader core and every built-in mod
#   4. build SC2 and compile DoL with DOL/compile.sh
#   5. inject ModLoader into the compiled HTML
#   6. produce in DoLModLoaderBuild/:
#        DoL-ModLoader-<version>-<sha>.zip
#      and optionally:
#        GameOriginalImagePack.mod.zip
#
# Usage:
#   ./build-local.sh [VERSION_LABEL]
#
# If VERSION_LABEL is omitted, the game version from DOL/version is used.
# The compiled HTML files stay in DoLModLoaderBuild/DOL/.
#
# Environment:
#   SKIP_UPDATE=1          reuse/do not fetch git sources
#   SKIP_YARN_INSTALL=1    reuse existing node_modules
#   SKIP_IMAGE_PACK=1      skip GameOriginalImagePack
#   BUILD_ROOT             default <repo>/.local-build
#   MODLOADER_REPO         default https://github.com/edabchann/sugarcube-2-ModLoader.git
#   SC2_REPO               default https://github.com/edabchann/sugarcube-2_Vrelnir.git
#   IMAGE_PACK_REPO        default https://github.com/edabchann/GameOriginalImagePackMod.git
#   DOL_REPO               default https://gitgud.io/Vrelnir/degrees-of-lewdity.git

set -Eeuo pipefail
shopt -s nullglob

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$ROOT/.local-build}"
WORK="$BUILD_ROOT/game-build"
MODLOADER_DIR="$ROOT/ModLoader"
DOL_DIR="$ROOT/DOL"
SC2_DIR="$ROOT/SC2"
GOP_DIR="$MODLOADER_DIR/mod/GameOriginalImagePack"
OUT_DIR="$MODLOADER_DIR/out"
PKG_DIR="$WORK/package"
MODLOADER_REPO="${MODLOADER_REPO:-https://github.com/edabchann/sugarcube-2-ModLoader.git}"
SC2_REPO="${SC2_REPO:-https://github.com/edabchann/sugarcube-2_Vrelnir.git}"
IMAGE_PACK_REPO="${IMAGE_PACK_REPO:-https://github.com/edabchann/GameOriginalImagePackMod.git}"
DOL_REPO="${DOL_REPO:-https://gitgud.io/Vrelnir/degrees-of-lewdity.git}"
SKIP_UPDATE="${SKIP_UPDATE:-0}"
SKIP_YARN_INSTALL="${SKIP_YARN_INSTALL:-0}"
SKIP_IMAGE_PACK="${SKIP_IMAGE_PACK:-0}"

mkdir -p "$WORK" "$BUILD_ROOT"
export npm_config_cache="${LOCAL_NPM_CACHE:-$BUILD_ROOT/npm-cache}"
export NPM_CONFIG_CACHE="$npm_config_cache"
export COREPACK_HOME="${COREPACK_HOME:-$BUILD_ROOT/corepack-cache}"
export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
export YARN_GLOBAL_FOLDER="${YARN_GLOBAL_FOLDER:-$BUILD_ROOT/yarn-global}"
export YARN_CACHE_FOLDER="${YARN_CACHE_FOLDER:-$BUILD_ROOT/yarn-cache}"
export YARN_ENABLE_GLOBAL_CACHE=false
export YARN_ENABLE_IMMUTABLE_INSTALLS=false
export YARN_NODE_LINKER=node-modules

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

for tool in git node npm zip python3; do
  command -v "$tool" >/dev/null 2>&1 || die "missing required command: $tool"
done
[[ -f "$ROOT/.gitmodules" ]] || die "this script must live in DoLModLoaderBuild repository root"
[[ "$(uname -s)" == "Linux" ]] || info "warning: this script is intended for Linux; continuing anyway"

# ---------- git sources ----------
update_depth_branch() {
  local dir="$1" repo="$2" branch="$3"
  if [[ -d "$dir/.git" ]]; then
    [[ "$SKIP_UPDATE" == 1 ]] && { info "reuse $dir"; return; }
    info "fetch $repo [$branch]"
    git -C "$dir" fetch --depth 1 --force origin "$branch"
    git -C "$dir" checkout -f FETCH_HEAD
  else
    info "clone $repo [$branch] -> $dir"
    rm -rf "$dir"
    git clone --depth 1 --branch "$branch" --single-branch "$repo" "$dir"
  fi
}

log "Update DOL + ModLoader submodules"
if [[ "$SKIP_UPDATE" != 1 ]]; then
  git -C "$ROOT" submodule sync --recursive
  git -C "$ROOT" submodule update --init --recursive --remote --depth 1
else
  [[ -e "$DOL_DIR/.git" ]] || die "DOL is missing and SKIP_UPDATE=1 was set"
  [[ -e "$MODLOADER_DIR/.git" ]] || die "ModLoader is missing and SKIP_UPDATE=1 was set"
  info "SKIP_UPDATE=1: keeping current DOL/ModLoader/submodules"
fi
[[ -f "$DOL_DIR/version" ]] || die "missing $DOL_DIR/version"
GAME_VERSION="$(tr -d '\r\n' < "$DOL_DIR/version")"
[[ -n "$GAME_VERSION" ]] || die "DOL/version is empty"

update_depth_branch "$SC2_DIR" "$SC2_REPO" TS2

if [[ "$SKIP_IMAGE_PACK" != 1 ]]; then
  update_depth_branch "$GOP_DIR" "$IMAGE_PACK_REPO" master
fi

# ---------- Node/Yarn ----------
ensure_corepack() {
  if command -v corepack >/dev/null 2>&1; then
    COREPACK_BIN="$(command -v corepack)"
  else
    COREPACK_BIN="$WORK/tools/corepack/node_modules/.bin/corepack"
    if [[ ! -x "$COREPACK_BIN" ]]; then
      log "Install local corepack"
      mkdir -p "$WORK/tools/corepack"
      npm install --prefix "$WORK/tools/corepack" --no-audit --no-fund corepack@0.34.5
    fi
  fi
}
ensure_corepack
yarn_in() {
  local dir="$1"; shift
  ( cd "$dir" && "$COREPACK_BIN" yarn "$@" )
}
info "node: $(node --version), yarn: $( cd "$MODLOADER_DIR" && "$COREPACK_BIN" yarn --version )"

yarn_install_if_needed() {
  local dir="$1"
  if [[ "$SKIP_YARN_INSTALL" != 1 || ! -d "$dir/node_modules" ]]; then
    yarn_in "$dir" install
  fi
}

# ---------- ModLoader core ----------
log "Build ModLoader core"
yarn_install_if_needed "$MODLOADER_DIR"
for task in ts:BeforeSC2 webpack:BeforeSC2 webpack:BeforeSC2-comp ts:ForSC2 webpack:insertTools tras:babel; do
  info "ModLoader: $task"
  yarn_in "$MODLOADER_DIR" run "$task"
done
PACK_TOOL="$MODLOADER_DIR/dist-insertTools/packModZip.js"
for d in dist-BeforeSC2 dist-BeforeSC2-comp dist-BeforeSC2-comp-babel dist-ForSC2 dist-insertTools; do
  [[ -d "$MODLOADER_DIR/$d" ]] || die "missing ModLoader build output: $d"
done
[[ -f "$PACK_TOOL" ]] || die "missing packModZip.js"

# ---------- built-in mods ----------
build_mod() {
  local name="$1"; shift
  local scripts="$1"; shift
  local boots="$1"; shift
  local dir="$MODLOADER_DIR/mod/$name"
  [[ -d "$dir" ]] || die "missing mod submodule: $dir"
  log "Build mod: $name"
  yarn_install_if_needed "$dir"
  local s
  if [[ -n "$scripts" ]]; then
    for s in $scripts; do
      info "$name: yarn run $s"
      yarn_in "$dir" run "$s"
    done
  fi
  local b
  for b in $boots; do
    [[ -f "$dir/$b" ]] || die "missing boot file: $dir/$b"
    (cd "$dir" && node "$PACK_TOOL" "$b")
  done
}

# Order copied from the workflow: TweeReplacerLinker must come before replacers.
build_mod ModSubUiAngularJs             "build:ts build:webpack"                 "boot.json"
build_mod ModLoaderGui                  "build:ts build:webpack"                 "boot.json"
build_mod ImageLoaderHook               "build:ts build:webpack build-core:webpack" "boot.json boot-core.json"
build_mod CheckGameVersion              "build:ts build:webpack"                 "boot.json"
build_mod Diff3WayMerge                 "build:ts build:webpack"                 "boot.json"
build_mod DoLTimeWrapperAddon            "build:ts build:webpack"                 "boot.json"
build_mod ModdedClothesAddon            "build:ts build:webpack"                 "boot.json"
build_mod ModdedFeatsAddon              "build:ts build:webpack"                 "boot.json"
build_mod ModdedHairAddon               "build:ts build:webpack"                 "boot.json"
build_mod ConflictChecker               "build:ts build:webpack"                 "boot.json"
build_mod SweetAlert2Mod                "build:ts build:webpack"                 "boot.json"
build_mod I18nTweeList                  "build:ts build:webpack"                 "boot.json"
build_mod I18nScriptList                "build:ts build:webpack"                 "boot.json"
build_mod ReplacePatch                  "build:ts build:webpack"                 "boot.json"
build_mod TweePrefixPostfixAddon        "build:ts build:webpack"                 "boot.json"
build_mod TweeReplacerLinker            "ts:type build:ts build:webpack"         "boot.json"
build_mod TweeReplacer                  "build:ts build:webpack"                 "boot.json"
build_mod I18nTweeReplacer              "build:ts build:webpack"                 "boot.json"
build_mod CheckDoLCompressorDictionaries "build:ts build:webpack"                "boot.json"
build_mod ModuleCssReplacer             "build:ts build:webpack"                 "boot.json"
build_mod BeautySelectorAddon           "build:ts build:webpack"                 "boot.json"
build_mod DoLHookWidget                 ""                                        "boot.json"
build_mod DoLLinkButtonFilter           "build:ts build:webpack"                 "boot.json"
build_mod HookMacroRng                  "build:ts build:webpack"                 "boot.json"
build_mod ImageLoaderHook2BeautySelectorAddon "build:ts build:webpack"           "boot.json"

# Copy exactly as js-copy-github-action did: keep mod/<Folder>/ relative
# to ModLoader, which is what modList.json expects.
log "Assemble ModLoader/out"
rm -rf "$OUT_DIR/mod"
mkdir -p "$OUT_DIR/mod"
copy_mod_zip() {
  local folder="$1" zip="$2"
  local src="$MODLOADER_DIR/mod/$folder/$zip"
  [[ -f "$src" ]] || die "missing mod artifact: $src"
  mkdir -p "$OUT_DIR/mod/$folder"
  cp -f "$src" "$OUT_DIR/mod/$folder/"
}
copy_mod_zip ModSubUiAngularJs              ModSubUiAngularJs.mod.zip
copy_mod_zip ModLoaderGui                   ModLoaderGui.mod.zip
copy_mod_zip ImageLoaderHook                'ModLoader DoL ImageLoaderHook.mod.zip'
copy_mod_zip ImageLoaderHook                'ModLoader ImageLoaderHookCore.mod.zip'
copy_mod_zip CheckGameVersion               CheckGameVersion.mod.zip
copy_mod_zip Diff3WayMerge                  Diff3WayMerge.mod.zip
copy_mod_zip DoLTimeWrapperAddon            DoLTimeWrapperAddon.mod.zip
copy_mod_zip ModdedClothesAddon             ModdedClothesAddon.mod.zip
copy_mod_zip ModdedFeatsAddon               ModdedFeatsAddon.mod.zip
copy_mod_zip ModdedHairAddon                ModdedHairAddon.mod.zip
copy_mod_zip ConflictChecker                ConflictChecker.mod.zip
copy_mod_zip SweetAlert2Mod                 SweetAlert2Mod.mod.zip
copy_mod_zip I18nTweeList                   I18nTweeList.mod.zip
copy_mod_zip I18nScriptList                 I18nScriptList.mod.zip
copy_mod_zip ReplacePatch                   ReplacePatcher.mod.zip
copy_mod_zip TweePrefixPostfixAddon         TweePrefixPostfixAddon.mod.zip
copy_mod_zip TweeReplacerLinker             TweeReplacerLinker.mod.zip
copy_mod_zip TweeReplacer                   TweeReplacer.mod.zip
copy_mod_zip I18nTweeReplacer               I18nTweeReplacer.mod.zip
copy_mod_zip CheckDoLCompressorDictionaries CheckDoLCompressorDictionaries.mod.zip
copy_mod_zip ModuleCssReplacer              ModuleCssReplacer.mod.zip
copy_mod_zip BeautySelectorAddon            BeautySelectorAddon.mod.zip
copy_mod_zip DoLHookWidget                  DoLHookWidget.mod.zip
copy_mod_zip DoLLinkButtonFilter            DoLLinkButtonFilter.mod.zip
copy_mod_zip HookMacroRng                   HookMacroRng.mod.zip
copy_mod_zip ImageLoaderHook2BeautySelectorAddon ImageLoaderHook2BeautySelectorAddon.mod.zip

for d in dist-BeforeSC2 dist-BeforeSC2-comp dist-BeforeSC2-comp-babel dist-ForSC2 dist-insertTools; do
  mkdir -p "$OUT_DIR/$d"
  cp -a "$MODLOADER_DIR/$d/." "$OUT_DIR/$d/"
done
cp -f "$MODLOADER_DIR/README.md" "$OUT_DIR/README.md"

# ---------- GameOriginalImagePack ----------
IMAGE_PACK_ZIP=""
if [[ "$SKIP_IMAGE_PACK" != 1 ]]; then
  log "Build GameOriginalImagePack"
  yarn_install_if_needed "$GOP_DIR"
  for s in build:ts build:webpack build:tools; do
    yarn_in "$GOP_DIR" run "$s"
  done
  [[ -d "$DOL_DIR/img" ]] || die "missing DOL/img"
  rm -rf "$GOP_DIR/img"
  cp -a "$DOL_DIR/img" "$GOP_DIR/img"
  GITHUB_OUTPUT="$WORK/github-output.txt" node "$ROOT/readGameVersion.js" "$DOL_DIR/game/01-config/sugarcubeConfig.js" >/dev/null
  GAME_VERSION_STRING="$(sed -n 's/^GameVersionString=//p' "$WORK/github-output.txt" | tail -n1 | tr -d '\r')"
  [[ -n "$GAME_VERSION_STRING" ]] || die "cannot parse GameVersionString"
  (cd "$GOP_DIR" && node dist-tools/bootJsonFillTool.js bootTemplate.json img "$GAME_VERSION_STRING")
  (cd "$GOP_DIR" && node "$PACK_TOOL" boot.json)
  IMAGE_PACK_ZIP="$ROOT/GameOriginalImagePack.mod.zip"
  cp -f "$GOP_DIR/GameOriginalImagePack.mod.zip" "$IMAGE_PACK_ZIP"
fi

# ---------- SC2 + DoL compile/inject ----------
log "Build SC2"
(cd "$SC2_DIR" && npm install --no-audit --no-fund && node build.js -d -u -b 2)
[[ -f "$SC2_DIR/locale/chs.js" ]] || die "missing SC2/locale/chs.js"

log "Compile DoL"
rm -f -- "$DOL_DIR"/Degrees\ of\ Lewdity*.html
[[ -f "$DOL_DIR/compile.sh" ]] || die "missing DOL/compile.sh"
# Newer DOL repositories ship prebuilt tweego binaries. Make sure they are executable.
[[ -f "$DOL_DIR/devTools/tweego/tweego_linux64" ]] && chmod +x "$DOL_DIR/devTools/tweego/tweego_linux64" || true
(cd "$DOL_DIR" && FORCE_VERSION="$GAME_VERSION" bash ./compile.sh)
GAME_HTML="$(find "$DOL_DIR" -maxdepth 1 -type f -name 'Degrees of Lewdity*.html' \
  ! -name '*.sc2patch.html' ! -name '*.mod.html' ! -name '*.mod-polyfill.html' \
  -print0 | xargs -0 -r ls -t | head -n1 || true)"
[[ -n "$GAME_HTML" && -f "$GAME_HTML" ]] || die "DOL compile produced no HTML"
PATCHED_HTML="$GAME_HTML.sc2patch.html"
MOD_HTML="$PATCHED_HTML.mod.html"
MOD_POLY_HTML="$PATCHED_HTML.mod-polyfill.html"

log "Patch SC2 and inject ModLoader"
node "$OUT_DIR/dist-insertTools/sc2PatchTool.js" "$GAME_HTML" "$SC2_DIR/locale/chs.js"
(cd "$OUT_DIR" && node "$OUT_DIR/dist-insertTools/insert2html.js" "$PATCHED_HTML" modList.json "$OUT_DIR/dist-BeforeSC2/BeforeSC2.js")
(cd "$OUT_DIR" && node "$OUT_DIR/dist-insertTools/insert2html-polyfill.js" "$PATCHED_HTML" modList.json \
  "$OUT_DIR/dist-BeforeSC2-comp/BeforeSC2.js" "$OUT_DIR/dist-BeforeSC2-comp/polyfillWebpack.js" ManualPolyfill.js)
[[ -s "$MOD_HTML" ]] || die "normal injected HTML is missing"
[[ -s "$MOD_POLY_HTML" ]] || die "polyfill injected HTML is missing"
grep -qF 'window.modDataValueZipList' "$MOD_HTML" || die "normal HTML missing ModLoader marker"
grep -qF 'window.mainStart' "$MOD_HTML" || die "normal HTML missing game entry marker"
grep -qF 'id="polyfillManual"' "$MOD_POLY_HTML" || die "polyfill HTML missing polyfill marker"

# ---------- package ----------
log "Package game"
rm -rf "$PKG_DIR"
mkdir -p "$PKG_DIR"
cp -f "$MOD_HTML" "$MOD_POLY_HTML" "$PKG_DIR/"
cp -a "$DOL_DIR/img" "$PKG_DIR/img"
SHA="$(git -C "$ROOT" rev-parse --short=8 HEAD 2>/dev/null || echo nogit)"
VERSION_LABEL="${1:-${VERSION:-$GAME_VERSION}}"
SAFE_VERSION="$(printf '%s' "$VERSION_LABEL" | tr -cs 'A-Za-z0-9._-' '-' | sed 's/^-//;s/-$//')"
[[ -n "$SAFE_VERSION" ]] || SAFE_VERSION="$GAME_VERSION"
OUT_ZIP="$ROOT/DoL-ModLoader-${SAFE_VERSION}-${SHA}.zip"
(cd "$PKG_DIR" && zip -qr "$OUT_ZIP" .)

log "Done"
info "game HTML: $MOD_HTML"
info "polyfill:  $MOD_POLY_HTML"
info "zip:       $OUT_ZIP"
info "zip size:  $(stat -c '%s bytes' "$OUT_ZIP")"
info "sha256:    $(sha256sum "$OUT_ZIP" | awk '{print $1}')"
if [[ -n "$IMAGE_PACK_ZIP" ]]; then
  info "imagepack: $IMAGE_PACK_ZIP"
  info "sha256:    $(sha256sum "$IMAGE_PACK_ZIP" | awk '{print $1}')"
fi
