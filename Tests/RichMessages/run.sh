#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build
swiftc -module-cache-path build/test-modules \
  Shared/Theme.swift WatchGPT/API/History/HistoryText.swift \
  WatchGPT/Formatting/{MathFormat,ByteSearch}.swift \
  WatchGPT/Formatting/Markdown/BlockParser.swift \
  WatchGPT/Formatting/Math/{MathNode,MathParser,MathMetrics,MathSymbols,InlineMath,InlineMathRenderer,PlainMath}.swift \
  WatchGPT/Formatting/Drawing/{Drawing,DrawExpression,DrawingParser}.swift \
  Tests/RichMessages/main.swift -o build/rich-message-tests
build/rich-message-tests
