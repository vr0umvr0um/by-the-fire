import 'dart:convert';

import 'package:crypto/crypto.dart';

const _prefix = 'url-';

/// The name of an entry outside the catalog (shared file, downloads). The id
/// of an M3U entry is its address, which may hold a password: only its hash
/// goes out, the same on every device.
String sharedId(String id) => id.contains('://')
    ? '$_prefix${sha1.convert(utf8.encode(id)).toString().substring(0, 16)}'
    : id;

/// Whether [id] stands for an address: see [sharedId].
bool isHashedId(String id) => id.startsWith(_prefix);
