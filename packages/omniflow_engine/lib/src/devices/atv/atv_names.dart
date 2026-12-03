/// Names the Android TV Remote protocol v2 code shares with the rest of the
/// engine.
library;

/// The mDNS service an Android TV or Google TV announces its remote on.
const atvRemoteService = '_androidtvremote2._tcp';

/// The remote service port. Pairing is on the next port up.
const atvRemotePort = 6466;
const atvPairingPort = 6467;

/// The device secret that holds the TV's certificate fingerprint, pinned
/// when the user types the code. It is also the proof the TV is paired.
const atvPairedSecret = 'certSha256';

/// The engine-wide client identity every TV trusts after pairing: an
/// RSA-2048 key as PKCS#1 PEM and its self-signed certificate as PEM.
const atvClientKeySecret = 'atvremote/clientKey';
const atvClientCertSecret = 'atvremote/clientCert';
