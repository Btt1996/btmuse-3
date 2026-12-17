/// Pure-Dart AES-128 (FIPS-197) block cipher with CBC mode and PKCS#7
/// padding. No dependencies.
///
/// This exists for HLS `EXT-X-KEY:METHOD=AES-128` segment decryption.
/// It is a straightforward, non-constant-time implementation: suitable
/// for decrypting media segments with a publicly fetched key, NOT for
/// protecting secrets against side-channel attackers.
library;

/// Decrypts [data] with AES-128-CBC using [key] (16 bytes) and [iv]
/// (16 bytes), removing PKCS#7 padding.
///
/// Throws [FormatException] if key/IV lengths are wrong, if [data] is
/// empty or not a multiple of 16 bytes, or if the padding is invalid.
List<int> aes128CbcDecrypt(List<int> data, List<int> key, List<int> iv) {
  _checkKeyIv(key, iv);
  if (data.isEmpty || data.length % 16 != 0) {
    throw FormatException(
        'AES-CBC ciphertext length ${data.length} is not a positive '
        'multiple of 16');
  }
  final roundKeys = _expandKey(key);
  final out = List<int>.filled(data.length, 0);
  var prev = List<int>.from(iv);
  for (var off = 0; off < data.length; off += 16) {
    final block = data.sublist(off, off + 16);
    final dec = _decryptBlock(block, roundKeys);
    for (var i = 0; i < 16; i++) {
      out[off + i] = dec[i] ^ prev[i];
    }
    prev = block;
  }
  // PKCS#7 unpad.
  final pad = out.last;
  if (pad < 1 || pad > 16 || pad > out.length) {
    throw const FormatException('Invalid PKCS#7 padding');
  }
  for (var i = out.length - pad; i < out.length; i++) {
    if (out[i] != pad) {
      throw const FormatException('Invalid PKCS#7 padding');
    }
  }
  return out.sublist(0, out.length - pad);
}

/// Encrypts [data] with AES-128-CBC using [key] (16 bytes) and [iv]
/// (16 bytes), adding PKCS#7 padding. Provided for tests/fixtures;
/// production code only needs decryption.
List<int> aes128CbcEncrypt(List<int> data, List<int> key, List<int> iv) {
  _checkKeyIv(key, iv);
  final pad = 16 - (data.length % 16);
  final padded = List<int>.from(data)..addAll(List<int>.filled(pad, pad));
  final roundKeys = _expandKey(key);
  final out = List<int>.filled(padded.length, 0);
  var prev = List<int>.from(iv);
  for (var off = 0; off < padded.length; off += 16) {
    final block = List<int>.generate(16, (i) => padded[off + i] ^ prev[i]);
    final enc = _encryptBlock(block, roundKeys);
    out.setRange(off, off + 16, enc);
    prev = enc;
  }
  return out;
}

void _checkKeyIv(List<int> key, List<int> iv) {
  if (key.length != 16) {
    throw FormatException('AES-128 key must be 16 bytes, got ${key.length}');
  }
  if (iv.length != 16) {
    throw FormatException('AES-CBC IV must be 16 bytes, got ${iv.length}');
  }
}

// --- S-boxes, computed from the GF(2^8) definition to avoid table typos. ---

int _gfMul(int a, int b) {
  var p = 0;
  for (var i = 0; i < 8; i++) {
    if (b & 1 != 0) p ^= a;
    final hi = a & 0x80;
    a = (a << 1) & 0xff;
    if (hi != 0) a ^= 0x1b;
    b >>= 1;
  }
  return p;
}

int _gfPow(int a, int e) {
  var r = 1;
  var base = a;
  while (e > 0) {
    if (e & 1 != 0) r = _gfMul(r, base);
    base = _gfMul(base, base);
    e >>= 1;
  }
  return r;
}

int _rotl8(int x, int n) => ((x << n) | (x >> (8 - n))) & 0xff;

final List<int> _sBox = _buildSBox();
final List<int> _invSBox = _buildInvSBox(_sBox);

List<int> _buildSBox() {
  return List<int>.generate(256, (i) {
    final inv = i == 0 ? 0 : _gfPow(i, 254);
    return (inv ^
            _rotl8(inv, 1) ^
            _rotl8(inv, 2) ^
            _rotl8(inv, 3) ^
            _rotl8(inv, 4) ^
            0x63) &
        0xff;
  });
}

List<int> _buildInvSBox(List<int> s) {
  final inv = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    inv[s[i]] = i;
  }
  return inv;
}

const List<int> _rcon = [
  0x01,
  0x02,
  0x04,
  0x08,
  0x10,
  0x20,
  0x40,
  0x80,
  0x1b,
  0x36
];

/// Returns 11 round keys, each 16 bytes in column-major state order
/// (byte index = column * 4 + row), matching FIPS-197 state layout.
List<List<int>> _expandKey(List<int> key) {
  final w = List<int>.from(key.map((b) => b & 0xff));
  for (var i = 4; i < 44; i++) {
    var t = w.sublist((i - 1) * 4, i * 4);
    if (i % 4 == 0) {
      t = [
        _sBox[t[1]] ^ _rcon[i ~/ 4 - 1],
        _sBox[t[2]],
        _sBox[t[3]],
        _sBox[t[0]],
      ];
    }
    for (var j = 0; j < 4; j++) {
      w.add(w[(i - 4) * 4 + j] ^ t[j]);
    }
  }
  return List<List<int>>.generate(11, (r) => w.sublist(r * 16, r * 16 + 16));
}

void _addRoundKey(List<int> s, List<int> rk) {
  for (var i = 0; i < 16; i++) {
    s[i] ^= rk[i];
  }
}

void _subBytes(List<int> s, List<int> box) {
  for (var i = 0; i < 16; i++) {
    s[i] = box[s[i]];
  }
}

/// State index = column*4+row. ShiftRows: row r rotates left by r columns.
void _shiftRows(List<int> s) {
  final t = List<int>.from(s);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 4; c++) {
      s[c * 4 + r] = t[((c + r) % 4) * 4 + r];
    }
  }
}

void _invShiftRows(List<int> s) {
  final t = List<int>.from(s);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 4; c++) {
      s[c * 4 + r] = t[((c - r) % 4) * 4 + r];
    }
  }
}

void _mixColumns(List<int> s) {
  for (var c = 0; c < 4; c++) {
    final a = s.sublist(c * 4, c * 4 + 4);
    s[c * 4 + 0] = _gfMul(a[0], 2) ^ _gfMul(a[1], 3) ^ a[2] ^ a[3];
    s[c * 4 + 1] = a[0] ^ _gfMul(a[1], 2) ^ _gfMul(a[2], 3) ^ a[3];
    s[c * 4 + 2] = a[0] ^ a[1] ^ _gfMul(a[2], 2) ^ _gfMul(a[3], 3);
    s[c * 4 + 3] = _gfMul(a[0], 3) ^ a[1] ^ a[2] ^ _gfMul(a[3], 2);
  }
}

void _invMixColumns(List<int> s) {
  for (var c = 0; c < 4; c++) {
    final a = s.sublist(c * 4, c * 4 + 4);
    s[c * 4 + 0] = _gfMul(a[0], 14) ^
        _gfMul(a[1], 11) ^
        _gfMul(a[2], 13) ^
        _gfMul(a[3], 9);
    s[c * 4 + 1] = _gfMul(a[0], 9) ^
        _gfMul(a[1], 14) ^
        _gfMul(a[2], 11) ^
        _gfMul(a[3], 13);
    s[c * 4 + 2] = _gfMul(a[0], 13) ^
        _gfMul(a[1], 9) ^
        _gfMul(a[2], 14) ^
        _gfMul(a[3], 11);
    s[c * 4 + 3] = _gfMul(a[0], 11) ^
        _gfMul(a[1], 13) ^
        _gfMul(a[2], 9) ^
        _gfMul(a[3], 14);
  }
}

List<int> _encryptBlock(List<int> input, List<List<int>> roundKeys) {
  final s = input.map((b) => b & 0xff).toList();
  _addRoundKey(s, roundKeys[0]);
  for (var round = 1; round < 10; round++) {
    _subBytes(s, _sBox);
    _shiftRows(s);
    _mixColumns(s);
    _addRoundKey(s, roundKeys[round]);
  }
  _subBytes(s, _sBox);
  _shiftRows(s);
  _addRoundKey(s, roundKeys[10]);
  return s;
}

List<int> _decryptBlock(List<int> input, List<List<int>> roundKeys) {
  final s = input.map((b) => b & 0xff).toList();
  _addRoundKey(s, roundKeys[10]);
  for (var round = 9; round >= 1; round--) {
    _invShiftRows(s);
    _subBytes(s, _invSBox);
    _addRoundKey(s, roundKeys[round]);
    _invMixColumns(s);
  }
  _invShiftRows(s);
  _subBytes(s, _invSBox);
  _addRoundKey(s, roundKeys[0]);
  return s;
}
