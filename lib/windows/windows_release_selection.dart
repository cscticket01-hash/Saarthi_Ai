/// Shared, pure selection policy for website-compatible Windows releases.
///
/// GitHub's releases endpoint is not a guarantee of highest semantic version:
/// Android releases and later backfills may appear first. Only a published
/// Windows release with its exact matching official installer is eligible.
class PublishedWindowsInstaller {
  const PublishedWindowsInstaller({
    required this.version,
    required this.fileName,
    required this.url,
    required this.notes,
    required this.digest,
    required this.sizeBytes,
    this.patchFileName = '',
    this.patchUrl = '',
    this.patchDigest = '',
    this.patchSizeBytes = 0,
    this.patchManifestUrl = '',
  });

  final String version;
  final String fileName;
  final String url;
  final String notes;
  final String digest;
  final int sizeBytes;
  final String patchFileName;
  final String patchUrl;
  final String patchDigest;
  final int patchSizeBytes;
  final String patchManifestUrl;

  bool get hasPatch =>
      patchFileName.isNotEmpty &&
      patchUrl.isNotEmpty &&
      patchDigest.isNotEmpty &&
      patchSizeBytes > 0 &&
      patchManifestUrl.isNotEmpty;
}

String? _verifiedReleaseAssetUrl(
  Map rawAsset,
  String tag,
  String expectedName,
) {
  if (rawAsset['name'] != expectedName) return null;
  final download = rawAsset['browser_download_url'];
  if (download is! String) return null;
  final uri = Uri.tryParse(download);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'github.com' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final expected = [
    'cscticket01-hash',
    'Saarthi_Ai',
    'releases',
    'download',
    tag,
    expectedName,
  ];
  if (uri.pathSegments.length != expected.length) return null;
  for (var index = 0; index < expected.length; index++) {
    if (uri.pathSegments[index] != expected[index]) return null;
  }
  return download;
}

/// Picks the highest valid numeric Windows version, independent of API order.
///
/// Does not fetch or download anything. The actual download remains protected
/// by the existing SHA-256/size verification policy.
PublishedWindowsInstaller? latestPublishedWindowsInstaller(List releases) {
  final tagPattern = RegExp(r'^windows-v(\d+)\.(\d+)\.(\d+)$');
  List<int>? bestParts;
  PublishedWindowsInstaller? best;

  for (final raw in releases) {
    if (raw is! Map || raw['draft'] == true || raw['prerelease'] == true) {
      continue;
    }
    final tag = raw['tag_name']?.toString() ?? '';
    final match = tagPattern.firstMatch(tag);
    if (match == null || raw['assets'] is! List) continue;

    final parts = [
      for (var index = 1; index <= 3; index++)
        int.tryParse(match.group(index)!) ?? -1,
    ];
    if (parts.any((part) => part < 0)) continue;
    if (bestParts != null) {
      var order = 0;
      for (var index = 0; index < 3; index++) {
        order = parts[index].compareTo(bestParts[index]);
        if (order != 0) break;
      }
      if (order <= 0) continue;
    }

    final version = parts.join('.');
    final fileName = 'Vidya_Saarthi_Setup_$version.exe';
    final patchFileName = 'Vidya_Saarthi_Windows_Patch_$version.zip';
    const manifestFileName = 'windows_patch_manifest.json';

    String? installerUrl;
    String installerDigest = '';
    int installerSize = 0;
    String? patchUrl;
    String patchDigest = '';
    int patchSize = 0;
    String? manifestUrl;

    for (final rawAsset in raw['assets'] as List) {
      if (rawAsset is! Map) continue;
      final exeUrl = _verifiedReleaseAssetUrl(rawAsset, tag, fileName);
      if (exeUrl != null) {
        installerUrl = exeUrl;
        installerDigest = rawAsset['digest']?.toString() ?? '';
        installerSize = rawAsset['size'] is num
            ? (rawAsset['size'] as num).toInt()
            : 0;
        continue;
      }
      final zipUrl = _verifiedReleaseAssetUrl(rawAsset, tag, patchFileName);
      if (zipUrl != null) {
        patchUrl = zipUrl;
        patchDigest = rawAsset['digest']?.toString() ?? '';
        patchSize = rawAsset['size'] is num
            ? (rawAsset['size'] as num).toInt()
            : 0;
        continue;
      }
      final mUrl = _verifiedReleaseAssetUrl(rawAsset, tag, manifestFileName);
      if (mUrl != null) {
        manifestUrl = mUrl;
      }
    }

    if (installerUrl != null) {
      bestParts = parts;
      best = PublishedWindowsInstaller(
        version: version,
        fileName: fileName,
        url: installerUrl,
        notes: raw['body']?.toString() ?? '',
        digest: installerDigest,
        sizeBytes: installerSize,
        patchFileName: patchUrl != null ? patchFileName : '',
        patchUrl: patchUrl ?? '',
        patchDigest: patchDigest,
        patchSizeBytes: patchSize,
        patchManifestUrl: manifestUrl ?? '',
      );
    }
  }
  return best;
}
