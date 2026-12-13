import 'dart:js_interop';

const hasBrowserHistory = true;

@JS('history.back')
external void browserBack();
