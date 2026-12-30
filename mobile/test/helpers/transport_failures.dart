import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:luqa_api/api.dart' as api;

/// How the generated client reports a request that never left the phone.
///
/// Shaped like the real thing down to the error number, because the sync queue
/// tells "never sent" from "sent, answer lost" by it.
api.ApiException noSignal() => _failed(
  const SocketException(
    'Connection refused',
    osError: OSError('Connection refused', 111),
  ),
);

/// How it reports one the server may have acted on before the line went dead.
api.ApiException answerLost() =>
    _failed(http.ClientException('Connection closed before full header'));

api.ApiException _failed(Exception cause) => api.ApiException.withInner(
  400,
  'connection failed',
  cause,
  StackTrace.current,
);
