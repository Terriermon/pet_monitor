# Put the pinned Flutter SDK's bin directory on PATH.
default:
    @just --list

bootstrap:
    flutter pub get --enforce-lockfile
    pnpm install --frozen-lockfile

lint:
    dart format --output=none --set-exit-if-changed apps/flutter_app/lib apps/flutter_app/test packages/dart/monitor_protocol/lib tools/codegen/test/peer.dart
    cd apps/flutter_app && flutter analyze --no-pub
    dart analyze packages/dart/monitor_protocol
    pnpm --filter @pet-monitor/protocol lint
    pnpm --filter @pet-monitor/web lint

test: test-protocol
    cd apps/flutter_app && flutter test --no-pub
    pnpm --filter @pet-monitor/web test

build-web:
    pnpm --filter @pet-monitor/web build

build-android:
    cd apps/flutter_app && flutter build apk --debug --no-pub

copy-web: build-web
    node tools/build/copy-web.mjs

generate:
    node tools/codegen/generate.mjs

check-generated:
    node tools/codegen/generate.mjs --check

test-protocol:
    node tools/codegen/test/exchange.mjs

test-media-web:
    node apps/web_app/test/media/smoke.mjs
