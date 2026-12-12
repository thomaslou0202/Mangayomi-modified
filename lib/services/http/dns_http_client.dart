import 'dart:async';
import 'dart:io';

/// Resolves a host name to IP address strings, the same shape rhttp's
/// `DnsSettings.dynamic` resolver takes, so one closure serves both stacks.
typedef HostResolver = Future<List<String>> Function(String host);

/// A Dart [HttpClient] that looks host names up with [resolver] instead of
/// the system DNS.
///
/// DoH and custom DNS used to reach only the rhttp client, so every request
/// forced onto the Dart client by MClient's option (extension repositories,
/// trackers, sync, update checks, video extractors) and the fallback taken
/// when rhttp cannot be created silently went through the system resolver.
///
/// For a direct HTTPS connection [HttpClient] treats whatever socket the
/// [HttpClient.connectionFactory] returns as already encrypted, so the
/// factory upgrades it itself with the original host name; connecting with
/// `SecureSocket.startConnect(ip)` instead would send the IP as SNI and
/// check the certificate against the IP, failing on every real site.
/// Through a proxy the factory only opens the TCP connection to the proxy
/// (resolved by the system, as before) and [HttpClient] builds the CONNECT
/// tunnel and TLS on top as usual; the target host is then resolved by the
/// proxy, which we cannot influence.
HttpClient createDnsHttpClient(HostResolver resolver) {
  final client = HttpClient();
  client.connectionFactory = (uri, proxyHost, proxyPort) async {
    if (proxyHost != null && proxyPort != null) {
      return Socket.startConnect(proxyHost, proxyPort);
    }
    final host = uri.host;
    final port = uri.port;
    final addresses = await _resolve(host, resolver);
    final connecting = _connectAny(addresses, port, host);
    if (uri.scheme != 'https') return connecting;
    return ConnectionTask.fromSocket(
      // No onBadCertificate: HttpClient only exposes a setter for its own
      // callback and nothing here sets one, so certificates are verified
      // against the host name exactly as a plain HttpClient would.
      connecting.socket.then(
        (socket) => SecureSocket.secure(socket, host: host),
      ),
      connecting.cancel,
    );
  };
  return client;
}

Future<List<InternetAddress>> _resolve(
  String host,
  HostResolver resolver,
) async {
  // An IP literal (including a bracket-free IPv6 host from Uri.host) needs no
  // lookup; sending it to a DoH provider would just fail.
  final literal = InternetAddress.tryParse(host);
  if (literal != null) return [literal];
  final ips = await resolver(host);
  final addresses = ips
      .map((ip) => InternetAddress.tryParse(ip.trim()))
      .whereType<InternetAddress>()
      .toList();
  if (addresses.isEmpty) {
    // Matches rhttp, whose resolver turns an empty answer into a connection
    // error. Falling back to the system DNS here would quietly undo the
    // setting for exactly the hosts the user enabled DoH to reach.
    throw SocketException('DNS lookup returned no addresses for $host');
  }
  return addresses;
}

/// Tries [addresses] in order, like `Socket.startConnect(host)` does with
/// the system lookup's results, so one unreachable record (often an IPv6
/// address on an IPv4-only network) does not fail the request.
ConnectionTask<Socket> _connectAny(
  List<InternetAddress> addresses,
  int port,
  String host,
) {
  ConnectionTask<Socket>? current;
  var cancelled = false;

  Future<Socket> run() async {
    Object? lastError;
    StackTrace? lastStack;
    for (final address in addresses) {
      if (cancelled) break;
      try {
        final task = await Socket.startConnect(address, port);
        current = task;
        if (cancelled) {
          task.cancel();
          break;
        }
        return await task.socket;
      } catch (e, st) {
        lastError = e;
        lastStack = st;
      }
    }
    if (cancelled) {
      throw SocketException('Connection to $host cancelled');
    }
    Error.throwWithStackTrace(
      lastError ?? SocketException('Could not connect to $host'),
      lastStack ?? StackTrace.current,
    );
  }

  return ConnectionTask.fromSocket(run(), () {
    cancelled = true;
    current?.cancel();
  });
}
