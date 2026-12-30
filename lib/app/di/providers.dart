import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart';

import '../../core/network/api_client.dart';
import '../../core/security/token_store.dart';
import '../../modules/pick_and_mix/pick_and_mix_providers.dart';
import '../../shared/features/authentication/data/offline_access_service.dart';

class AppDependencies {
  final tokenStore = TokenStore(
    const FlutterSecureStorage(webOptions: WebOptions(useSessionStorage: true)),
  );
  late final ApiClient apiClient;
  late final PickAndMixDependencies pickAndMix;
  late final OfflineAccessService? offlineAccessService;

  AppDependencies() {
    apiClient = ApiClient(tokenStore);
    pickAndMix = PickAndMixDependencies(apiClient, tokenStore);
    offlineAccessService =
        kIsWeb ? null : OfflineAccessService(queue: pickAndMix.offlineQueue);
  }

  void dispose() => pickAndMix.dispose();
}
