#!/usr/bin/env bash
# 运行不依赖设备的支付通知及 OCR 文字样例。
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
source tools/build-env.sh
mkdir -p "$BUILD_ENV"
node tools/test-payments/payment_text_test.cjs
libs=("$GRADLE_USER_HOME"/wrapper/dists/gradle-8.12-all/*/gradle-8.12/lib)
lib=${libs[0]}
jars=("$lib"/kotlin-stdlib-*.jar)
stdlib=${jars[0]}
[[ -f "$stdlib" ]] || { echo "请先构建 Android 版本以准备 Gradle 8.12" >&2; exit 1; }
java -cp "$lib/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -classpath "$stdlib" \
  -d "$BUILD_ENV/parser.jar" app/android/app/src/main/kotlin/com/k1ngmew/liangrenzhang/PaymentParser.kt \
  tools/test-payments/PaymentParserTest.kt
java -cp "$BUILD_ENV/parser.jar:$stdlib" com.k1ngmew.liangrenzhang.PaymentParserTestKt
