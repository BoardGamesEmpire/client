// Flutter's default bootstrap, without its service worker (#418).
//
// The default passes the loader a service-worker version that flutter_tools
// picks at random on every build, so no two builds of one commit produced
// the same flutter_bootstrap.js. The worker itself is deprecated, and on the
// pinned Flutter it only unregisters itself, so leaving it out loses nothing.
//
// This file is a template: flutter_tools fills in names written in double
// braces wherever they appear, comments included. Naming the service-worker
// one here, even in a comment, would bring the random value back.

// Chrome and Edge keep 10 frames of an error's stack unless told otherwise
// (#620). Most of a crash report's 10 were the framework's own, and the ones
// cut off are those that say what started the call. Building an error with
// 100 costs a few microseconds. It has to run before the app's code loads,
// and does no harm in other browsers.
Error.stackTraceLimit = 100;

{{flutter_js}}
{{flutter_build_config}}
_flutter.loader.load();
