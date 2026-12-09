# Project-local Windows experiment

Based on flutter_inappwebview_windows 0.6.0.

Only the document-start script containing the exact marker
`const marker = 'ocr-embedded-probe-v1';`
is registered through WebView2 AddScriptToExecuteOnDocumentCreated.

All other scripts retain the upstream DevTools registration path.

Native registration identifiers have the prefix `ocr-native-frame:`
and are removed through RemoveScriptToExecuteOnDocumentCreated.

This experiment does not read cookies, change network requests,
disable browser security, or implement DRM handling.

A successful build or unit-test run does not establish that a live
site exposes a usable video URL. On-device validation is required.