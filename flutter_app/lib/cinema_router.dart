import 'dart:async';

import 'package:flutter/material.dart';

import 'cinema_history_stub.dart'
    if (dart.library.js_interop) 'cinema_history_web.dart';

typedef CinemaLocation = ({List<Uri> routes, bool browserParent});

class CinemaRouteParser extends RouteInformationParser<CinemaLocation> {
  @override
  Future<CinemaLocation> parseRouteInformation(
    RouteInformation routeInformation,
  ) async {
    final uri = routeInformation.uri;
    final state = routeInformation.state;
    final stack = state is Map ? state['routes'] : null;
    if (stack is List &&
        stack.isNotEmpty &&
        stack.every((item) => item is String)) {
      final routes = stack.cast<String>().map(Uri.tryParse).toList();
      if (routes.every((route) => route != null) && routes.last == uri) {
        return (
          routes: routes.cast<Uri>(),
          browserParent: state is Map && state['browserParent'] == true,
        );
      }
    }
    if (uri.path == '/') {
      for (final key in ['movie', 'profile']) {
        final id = int.tryParse(uri.queryParameters[key] ?? '');
        if (id != null && id > 0) {
          return (
            routes: [
              Uri(path: '/'),
              Uri(path: '/$key/$id'),
            ],
            browserParent: false,
          );
        }
      }
    }
    if (uri.path == '/membership/checkout') {
      return (
        routes: [
          Uri(path: '/'),
          Uri(path: '/membership'),
          uri,
        ],
        browserParent: false,
      );
    }
    return (
      routes: isCatalogRoute(uri) ? [uri] : [Uri(path: '/'), uri],
      browserParent: false,
    );
  }

  @override
  RouteInformation restoreRouteInformation(CinemaLocation configuration) =>
      RouteInformation(
        uri: configuration.routes.last,
        state: {
          'routes': configuration.routes.map((uri) => uri.toString()).toList(),
          'browserParent': configuration.browserParent,
        },
      );
}

bool isCatalogRoute(Uri uri) => const [
  '/',
  '/discover',
  '/genres',
  '/thriller',
  '/trailers',
  '/trending',
].contains(uri.path);

class CinemaRouter extends RouterDelegate<CinemaLocation>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<CinemaLocation> {
  CinemaRouter(this.buildScreen);

  final Widget Function(Uri, BuildContext) buildScreen;
  @override
  final navigatorKey = GlobalKey<NavigatorState>();
  List<Uri> _routes = [Uri(path: '/')];
  bool _browserParent = false;
  bool _backPending = false;
  final _results = <int, Completer<Object?>>{};
  final _storage = PageStorageBucket();

  @override
  CinemaLocation get currentConfiguration =>
      (routes: _routes, browserParent: _browserParent);

  @override
  Future<void> setNewRoutePath(CinemaLocation configuration) async {
    final previous = _routes;
    _routes = configuration.routes;
    _browserParent = configuration.browserParent;
    _backPending = false;
    for (final index in _results.keys.toList()) {
      if (index >= _routes.length || _routes[index] != previous[index]) {
        _results.remove(index)?.complete();
      }
    }
  }

  Future<T?> push<T>(BuildContext context, Uri uri) async {
    if (_backPending || _routes.last == uri) return null;
    final result = Completer<Object?>();
    Router.navigate(context, () {
      if (isCatalogRoute(uri)) {
        for (final pending in _results.values) {
          pending.complete();
        }
        _results.clear();
        _routes = [uri];
      } else {
        _routes = [..._routes, uri];
        _results[_routes.length - 1] = result;
      }
      _browserParent = !isCatalogRoute(uri);
      notifyListeners();
    });
    return isCatalogRoute(uri) ? null : (await result.future) as T?;
  }

  @override
  Widget build(BuildContext context) => _CinemaRouterScope(
    router: this,
    child: Navigator(
      key: navigatorKey,
      pages: [
        for (final (index, uri) in _routes.indexed)
          MaterialPage<Object?>(
            key: index == 0
                ? const ValueKey('catalog')
                : ValueKey((index, uri)),
            canPop:
                index != _routes.length - 1 ||
                !_browserParent ||
                !hasBrowserHistory,
            onPopInvoked: (didPop, result) {
              if (didPop) {
                _results.remove(index)?.complete(result);
              } else if (index == _routes.length - 1 &&
                  index > 0 &&
                  _browserParent &&
                  hasBrowserHistory &&
                  !_backPending) {
                _backPending = true;
                browserBack();
              }
            },
            child: PageStorage(
              bucket: _storage,
              child: KeyedSubtree(
                key: PageStorageKey((index, index == 0 ? '/' : uri)),
                child: Builder(builder: (context) => buildScreen(uri, context)),
              ),
            ),
          ),
      ],
      onDidRemovePage: (page) {
        final key = page.key;
        if (key is! ValueKey<(int, Uri)>) return;
        final (index, uri) = key.value;
        if (index != _routes.length - 1 || _routes.last != uri) return;
        if (_browserParent && hasBrowserHistory) {
          if (!_backPending) {
            _backPending = true;
            browserBack();
          }
          return;
        }
        Router.neglect(context, () {
          _routes = _routes.sublist(0, index);
          _browserParent = false;
          notifyListeners();
        });
      },
    ),
  );
}

class _CinemaRouterScope extends InheritedWidget {
  const _CinemaRouterScope({required this.router, required super.child});
  final CinemaRouter router;

  @override
  bool updateShouldNotify(_CinemaRouterScope oldWidget) => false;
}

Future<T?> openCinemaRoute<T>(
  BuildContext context,
  Uri uri,
  WidgetBuilder fallback,
) {
  final scope = context.getInheritedWidgetOfExactType<_CinemaRouterScope>();
  return scope == null
      ? Navigator.of(context).push<T>(MaterialPageRoute(builder: fallback))
      : scope.router.push<T>(context, uri);
}

Uri cinemaDetailUri(String type, int? id, {String? name, int tab = 0}) {
  final query = {
    if (id == null && name != null) 'name': name,
    if (tab != 0) 'tab': '$tab',
  };
  return Uri(
    path: id == null ? '/$type' : '/$type/$id',
    queryParameters: query.isEmpty ? null : query,
  );
}
