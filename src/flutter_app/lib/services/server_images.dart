// Where the server's pages and covers are fetched and kept (v2.17 Item 5). Like
// every other call to the server, a redirect is never followed, and a picture
// is read only up to a limit, as it arrives: a page to the size the reader
// unpacks, a cover to 16 MB. Past it, or past what the server said it would
// send, the picture fails and nothing is kept.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import 'zip_reader.dart' show maxPageBytes;

/// Set while the app has gone offline (v2.18 Item 5): no picture is fetched
/// from the server, only those already kept are shown.
bool serverImagesOffline = false;

/// The largest cover kept.
const maxCoverBytes = 16 * 1024 * 1024;

/// The server's pages, for the reader.
final serverPageCache = CacheManager(Config('digib00age-server-pages',
    fileService: CappedFileService(maxPageBytes)));

/// The server's covers, wherever one is shown.
final serverCoverCache = CacheManager(Config('digib00age-server-covers',
    fileService: CappedFileService(maxCoverBytes)));

/// Fetches files for a [CacheManager], never following a redirect, and fails
/// any that comes to more than [limit] bytes or more than its stated length.
class CappedFileService extends FileService {
  CappedFileService(this.limit, {this._client});

  final int limit;
  final http.Client? _client;

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    if (serverImagesOffline) throw const ServerOffline();
    final request = http.Request('GET', Uri.parse(url))
      ..followRedirects = false;
    if (headers != null) request.headers.addAll(headers);
    final client = _client ?? http.Client();
    final http.StreamedResponse res;
    try {
      res = await client.send(request);
    } catch (_) {
      if (_client == null) client.close();
      rethrow;
    }
    final length = res.contentLength;
    if (length != null && length > limit) {
      if (_client == null) client.close();
      throw const FormatException('The picture is too large');
    }
    // A redirect, or no picture: what follows isn't read.
    if (res.statusCode != 200 && res.statusCode != 201) {
      if (_client == null) client.close();
    }
    return _CappedResponse(HttpGetResponse(res),
        math.min(length ?? limit, limit), _client == null ? client : null);
  }
}

/// The app has gone offline, so nothing is fetched.
class ServerOffline implements Exception {
  const ServerOffline();
  @override
  String toString() => 'Gone offline';
}

class _CappedResponse implements FileServiceResponse {
  _CappedResponse(this._inner, this._limit, this._owned);

  final HttpGetResponse _inner;
  final int _limit;
  final http.Client? _owned;

  @override
  Stream<List<int>> get content async* {
    try {
      var total = 0;
      await for (final chunk in _inner.content) {
        total += chunk.length;
        if (total > _limit) {
          throw const FormatException('The picture is too large');
        }
        yield chunk;
      }
    } finally {
      _owned?.close();
    }
  }

  @override
  int? get contentLength => _inner.contentLength;

  @override
  int get statusCode => _inner.statusCode;

  @override
  DateTime get validTill => _inner.validTill;

  @override
  String? get eTag => _inner.eTag;

  @override
  String get fileExtension => _inner.fileExtension;
}
