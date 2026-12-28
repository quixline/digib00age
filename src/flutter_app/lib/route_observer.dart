// ignore: deprecated_member_use
import 'package:flutter/material.dart';

// Shared across main.dart (registered on MaterialApp.navigatorObservers) and
// ShellScreen (subscribes via RouteAware.didPopNext) so returning to the
// shell after closing a reader can trigger a sync check — ShellScreen is
// only pushed once at app start, so its own initState() never re-fires on
// back-navigation (v2.5 Item 3).
final RouteObserver<ModalRoute<void>> routeObserver = RouteObserver<ModalRoute<void>>();

// Separate instance for the shell's nested content Navigator (home/browse/
// series/issue pages): a NavigatorObserver is tied to one Navigator, so the
// root observer above can't also observe these. BrowseScreen subscribes to this
// one so it can re-fetch when a series/issue page is popped back to it.
final RouteObserver<ModalRoute<void>> contentRouteObserver = RouteObserver<ModalRoute<void>>();
