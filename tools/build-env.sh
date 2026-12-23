# 只在构建子进程中加载。把工具生成的文件放在项目内，保留现有签名材料的只读路径。
# 外置盘上的预装工具副本放在 dist/.build-env/tools 下，使用方法见 docs/消费识别与验收.md。
BUILD_ENV="$ROOT/dist/.build-env"
if [[ -d "$BUILD_ENV/tools/flutter_ohos" ]]; then
  export PROJECT_TOOLS="$BUILD_ENV/tools"
  export COUPLE_LEDGER_KEYS=${COUPLE_LEDGER_KEYS:-$HOME/.couple-ledger-keys}
  export CA_FILE=${CA_FILE:-$HOME/.couple-ledger-ca/ca.crt}
  export HOME="$BUILD_ENV/home" TMPDIR="$BUILD_ENV/tmp"
  mkdir -p "$HOME" "$TMPDIR"
  export TEMP="$TMPDIR" TMP="$TMPDIR"
  export XDG_CACHE_HOME="$HOME/.cache" XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export ANDROID_USER_HOME="$HOME/.android" ANDROID_PREFS_ROOT="$HOME"
  export npm_config_cache="$HOME/.npm" DART_SUPPRESS_ANALYTICS=true
  export JAVA_TOOL_OPTIONS="-Duser.home=$HOME -Djava.io.tmpdir=$TMPDIR -XX:-UsePerfData"
  export GRADLE_OPTS="-Dorg.gradle.daemon=false -Dorg.gradle.workers.max=4"
fi
source "$ROOT/tools/dev-env.sh"
