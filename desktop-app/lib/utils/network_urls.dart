/// Whether [text] is the URL of a node or an indexer: `http` or `https`, with
/// a host, and nothing else around it.
bool isNetworkUrl(String text) {
  if (text.contains(RegExp(r'\s'))) return false;
  final uri = Uri.tryParse(text);
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
}

/// The host of the network URL [url], with its port when the URL names one.
String networkHostAndPort(String url) {
  final uri = Uri.parse(url);
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}
