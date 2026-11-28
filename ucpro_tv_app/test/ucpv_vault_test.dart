import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ucpro_tv_app/core/config/app_config.dart';
import 'package:ucpro_tv_app/core/security/aes_gcm_engine.dart';
import 'package:ucpro_tv_app/core/security/ucpv_vault_codec.dart';
import 'package:ucpro_tv_app/data/models/vault_video.dart';
import 'package:ucpro_tv_app/data/services/loopback_stream_server.dart';
import 'package:ucpro_tv_app/data/services/vault_repository.dart';
import 'package:ucpro_tv_app/data/services/wifi_share_service.dart';

Uint8List _hex(String s) {
  final clean = s.replaceAll(RegExp(r'\s+'), '');
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('NIST SP 800-38D AES-256-GCM Compliance', () {
    test('Test Case 13: zero key, zero IV, empty plaintext', () {
      final key = Uint8List(32);
      final iv = Uint8List(12);
      final out = AesGcmEngine.encryptSync(key: key, nonce: iv, plaintext: Uint8List(0));
      expect(_toHex(out), equals('530f8afbc74536b9a963b4f1c4cb738b'));
      final dec = AesGcmEngine.decryptSync(key: key, nonce: iv, ciphertextWithTag: out);
      expect(dec, isEmpty);
    });

    test('Test Case 14: zero key, zero IV, 16-byte zero plaintext', () {
      final key = Uint8List(32);
      final iv = Uint8List(12);
      final pt = Uint8List(16);
      final out = AesGcmEngine.encryptSync(key: key, nonce: iv, plaintext: pt);
      expect(
        _toHex(out),
        equals('cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919'),
      );
      final dec = AesGcmEngine.decryptSync(key: key, nonce: iv, ciphertextWithTag: out);
      expect(dec, equals(pt));
    });

    test('Test Case 16: non-zero key, IV, plaintext, and AAD', () {
      final key = _hex('feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308');
      final iv = _hex('cafebabefacedbaddecaf888');
      final pt = _hex(
        'd9313225f88406e5a55909c5aff5269a'
        '86a7a9531534f7da2e4c303d8a318a72'
        '1c3c0c95956809532fcf0e2449a6b525'
        'b16aedf5aa0de657ba637b39',
      );
      final aad = _hex('feedfacedeadbeeffeedfacedeadbeefabaddad2');
      final expectedCt =
          '522dc1f099567d07f47f37a32a84427d'
          '643a8cdcbfe5c0c97598a2bd2555d1aa'
          '8cb08e48590dbb3da7b08b1056828838'
          'c5f61e6393ba7a0abcc9f662';
      final expectedTag = '76fc6ece0f4e1768cddf8853bb2d551b';

      final out = AesGcmEngine.encryptSync(key: key, nonce: iv, plaintext: pt, aad: aad);
      expect(_toHex(out), equals(expectedCt + expectedTag));

      final dec = AesGcmEngine.decryptSync(key: key, nonce: iv, ciphertextWithTag: out, aad: aad);
      expect(dec, equals(pt));

      // 1-bit tamper in ciphertext must fail authentication
      final tampered = Uint8List.fromList(out);
      tampered[5] ^= 0x01;
      expect(
        () => AesGcmEngine.decryptSync(key: key, nonce: iv, ciphertextWithTag: tampered, aad: aad),
        throwsA(isA<VaultAuthenticationException>()),
      );
    });
  });

  group('UCPV Encrypted Vault & Loopback Range Streaming', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ucpro_vault_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('streams multi-chunk video into encrypted .ucpv, conceals plaintext, supports O(1) Range seeks & detects tamper', () async {
      // Synthesize a 200 KiB mock MP4 payload spanning 4 encrypted 64 KiB chunks.
      const totalSize = 200 * 1024 + 333;
      final rawVideo = Uint8List(totalSize);
      rawVideo.setRange(0, 12, utf8.encode('\x00\x00\x00\x18ftypisom'));
      for (var i = 12; i < totalSize; i++) {
        rawVideo[i] = (i * 31 + 17) & 0xFF;
      }

      final ucpvFile = File(p.join(tempDir.path, 'sample.ucpv'));
      final meta = UcpvMetadata(
        id: 'vid-001',
        title: 'Secret Cinema Title',
        subtitle: 'S1:E1',
        quality: '1080p',
        mimeType: 'video/mp4',
        createdAt: DateTime.utc(2026, 11, 25),
      );

      final writer = UcpvVaultWriter(
        targetFile: ucpvFile,
        metadata: meta,
        forceSoftware: true,
      );
      await writer.open();
      // Feed irregular chunk sizes just like real network packets
      for (var offset = 0; offset < rawVideo.length; offset += 7777) {
        final end = (offset + 7777).clamp(0, rawVideo.length);
        await writer.addBytes(rawVideo.sublist(offset, end));
      }
      final writtenHeader = await writer.finish();
      expect(writtenHeader.plaintextLength, equals(totalSize));

      // Verify raw ciphertext file hides both MP4 headers and title metadata
      final rawDiskBytes = await ucpvFile.readAsBytes();
      final diskLatin1 = latin1.decode(rawDiskBytes, allowInvalid: true);
      expect(diskLatin1.contains('ftypisom'), isFalse);
      expect(diskLatin1.contains('Secret Cinema Title'), isFalse);

      // Authenticate and verify loopback HTTP 206 Range streaming
      final server = LoopbackStreamServer();
      try {
        final streamUri = await server.startForFile(ucpvFile, forceSoftware: true);

        final client = HttpClient();
        try {
          // 1) Cross-chunk HTTP Range request (crosses chunk 0 -> chunk 1 -> chunk 2)
          final req = await client.getUrl(streamUri);
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=50000-140000');
          final res = await req.close();
          expect(res.statusCode, equals(HttpStatus.partialContent));
          expect(res.headers.value(HttpHeaders.contentRangeHeader), equals('bytes 50000-140000/$totalSize'));
          final rangeBytes = (await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
          expect(rangeBytes, equals(rawVideo.sublist(50000, 140001)));

          // 2) Invalid session token must return 403 Forbidden
          final badUri = streamUri.replace(path: '/stream/forged_token/vid-001.mp4');
          final badReq = await client.getUrl(badUri);
          final badRes = await badReq.close();
          await badRes.drain<void>();
          expect(badRes.statusCode, equals(HttpStatus.forbidden));
        } finally {
          client.close(force: true);
        }
      } finally {
        await server.stop();
      }

      // 3) Tamper 1 byte in encrypted payload -> verification must fail
      final tamperedFile = File(p.join(tempDir.path, 'tampered.ucpv'));
      final tamperedBytes = Uint8List.fromList(rawDiskBytes);
      tamperedBytes[tamperedBytes.length - 25] ^= 0x80;
      await tamperedFile.writeAsBytes(tamperedBytes);

      await expectLater(
        () => UcpvVaultCodec.verifyContainer(tamperedFile, fullScan: true, forceSoftware: true),
        throwsA(isA<VaultAuthenticationException>()),
      );
    });
  });

  group('End-to-End Wi-Fi P2P Encrypted Video Sharing', () {
    late Directory dirA;
    late Directory dirB;

    setUp(() async {
      dirA = await Directory.systemTemp.createTemp('ucpro_peer_a_');
      dirB = await Directory.systemTemp.createTemp('ucpro_peer_b_');
    });

    tearDown(() async {
      if (await dirA.exists()) await dirA.delete(recursive: true);
      if (await dirB.exists()) await dirB.delete(recursive: true);
    });

    test('transfers encrypted .ucpv over Wi-Fi with PIN auth, SHA-256 check, and offline playback on Peer B', () async {
      final vaultA = VaultRepository(overrideVaultDir: dirA, useInMemoryIndex: true);
      final vaultB = VaultRepository(overrideVaultDir: dirB, useInMemoryIndex: true);
      await vaultA.init();
      await vaultB.init();

      // Create an encrypted video on Device A
      final originalVideo = Uint8List.fromList(List<int>.generate(95000, (i) => (i * 13 + 7) & 0xFF));
      final encFileA = await vaultA.allocateEncryptedFile('movie-42');
      final writer = UcpvVaultWriter(
        targetFile: encFileA,
        metadata: UcpvMetadata(
          id: 'movie-42',
          title: 'Interstellar Offline Cut',
          quality: '1080p',
          createdAt: DateTime.utc(2026, 11, 25),
        ),
        forceSoftware: true,
      );
      await writer.open();
      await writer.addBytes(originalVideo);
      final headerA = await writer.finish();
      final statA = await encFileA.stat();
      final shaA = await UcpvVaultCodec.sha256File(encFileA);

      final videoA = VaultVideo(
        id: 'movie-42',
        title: 'Interstellar Offline Cut',
        quality: '1080p',
        encryptedFilePath: encFileA.path,
        plaintextBytes: headerA.plaintextLength,
        encryptedBytes: statA.size,
        sha256: shaA,
        createdAt: DateTime.utc(2026, 11, 25),
      );
      await vaultA.addOrUpdate(videoA);

      final sender = WifiShareService(
        vault: vaultA,
        allowLoopbackForTests: true,
        forceSoftwareCrypto: true,
      );
      final receiver = WifiShareService(
        vault: vaultB,
        allowLoopbackForTests: true,
        forceSoftwareCrypto: true,
      );

      try {
        final session = await sender.startHosting(videoA, overrideBindIp: '127.0.0.1');
        expect(session.pin.length, equals(6));

        // Verify share code parsing
        final parsed = WifiShareService.parseShareCode(session.shareCode);
        expect(parsed, isNotNull);
        expect(parsed!.ip, equals('127.0.0.1'));
        expect(parsed.port, equals(session.port));
        expect(parsed.pin, equals(session.pin));

        // Wrong PIN must be rejected
        await expectLater(
          () => receiver.receiveFromPeer(ip: '127.0.0.1', port: session.port, pin: '000000' == session.pin ? '111111' : '000000'),
          throwsA(isA<HttpException>()),
        );

        // Correct PIN transfers, verifies SHA-256 + GCM, and imports into Peer B's vault
        final importedOnB = await receiver.receiveFromPeer(
          ip: '127.0.0.1',
          port: session.port,
          pin: session.pin,
        );
        expect(importedOnB.title, equals('Interstellar Offline Cut'));
        expect(importedOnB.importedViaWifi, isTrue);
        expect(vaultB.videos.length, equals(1));

        // Verify Peer B can decrypt the exact original video offline
        final fileB = File(importedOnB.encryptedFilePath);
        final rafB = await fileB.open(mode: FileMode.read);
        try {
          final headerB = await UcpvVaultCodec.inspectRandomAccess(rafB, forceSoftware: true);
          final decryptedB = <int>[];
          await for (final chunk in UcpvVaultCodec.decryptRange(
            raf: rafB,
            header: headerB,
            start: 0,
            end: headerB.plaintextLength - 1,
            forceSoftware: true,
          )) {
            decryptedB.addAll(chunk);
          }
          expect(decryptedB, equals(originalVideo));
        } finally {
          await rafB.close();
        }
      } finally {
        await sender.stopHosting();
        sender.dispose();
        receiver.dispose();
      }
    });
  });

  group('Security Allowlist & LAN Checks', () {
    test('enforces strict HTTPS domain allowlist for WebView', () {
      expect(AppConfig.isAllowedNavigation(Uri.parse('https://ucpro-tv-main.vercel.app/#/movies')), isTrue);
      expect(AppConfig.isAllowedNavigation(Uri.parse('http://ucpro-tv-main.vercel.app/')), isFalse);
      expect(AppConfig.isAllowedNavigation(Uri.parse('https://malicious-ads.example/click')), isFalse);
      expect(AppConfig.isAllowedNavigation(Uri.parse('javascript:alert(1)')), isFalse);
      expect(AppConfig.isAllowedNavigation(Uri.parse('file:///data/data/secret')), isFalse);
    });

    test('validates private RFC-1918 LAN IPv4 addresses only for Wi-Fi sharing', () {
      expect(AppConfig.isPrivateLanIpv4('192.168.1.45'), isTrue);
      expect(AppConfig.isPrivateLanIpv4('192.168.43.1'), isTrue);
      expect(AppConfig.isPrivateLanIpv4('10.0.0.12'), isTrue);
      expect(AppConfig.isPrivateLanIpv4('172.20.10.1'), isTrue);
      expect(AppConfig.isPrivateLanIpv4('8.8.8.8'), isFalse);
      expect(AppConfig.isPrivateLanIpv4('172.32.0.1'), isFalse);
    });
  });
}
