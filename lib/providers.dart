import 'package:coad_customer_calls/data/app_dependencies.dart';
import 'package:coad_customer_calls/data/assistant_repository.dart';
import 'package:coad_customer_calls/data/auth_repository.dart';
import 'package:coad_customer_calls/data/b2_upload_repository.dart';
import 'package:coad_customer_calls/data/general_schedule_repository.dart';
import 'package:coad_customer_calls/data/gosu_sales_calls_repository.dart';
import 'package:coad_customer_calls/data/gosu_sites_repository.dart';
import 'package:coad_customer_calls/data/sales_calls_repository.dart';
import 'package:coad_customer_calls/data/usage_repository.dart';
import 'package:coad_customer_calls/data/ai_extractor_service.dart';
import 'package:coad_customer_calls/data/auth_controller.dart';
import 'package:coad_customer_calls/data/business_card_repository.dart';
import 'package:coad_customer_calls/data/business_license_repository.dart';
import 'package:coad_customer_calls/data/support_call_log_repository.dart';
import 'package:coad_customer_calls/data/support_as_quote_repository.dart';
import 'package:coad_customer_calls/data/support_as_visit_team_repository.dart';
import 'package:coad_customer_calls/data/support_supabase.dart';
import 'package:coad_customer_calls/data/support_unit_price_repository.dart';
import 'package:coad_customer_calls/data/kakao_local_client.dart';
import 'package:coad_customer_calls/data/mes_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'data/auth_controller.dart';

/// [main]에서 `overrideWithValue`로 주입.
final appDependenciesProvider = Provider<AppDependencies>((ref) {
  throw UnimplementedError('appDependenciesProvider must be overridden');
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(ref.watch(appDependenciesProvider));
});

final salesCallsRepositoryProvider = Provider<SalesCallsRepository>((ref) {
  return SalesCallsRepository(ref.watch(appDependenciesProvider));
});

final gosuSalesCallsRepositoryProvider = Provider<GosuSalesCallsRepository>((
  ref,
) {
  return GosuSalesCallsRepository();
});

/// 고수 사이트 홈페이지 문의 (coad-gosu-followup 동기화 결과).
final gosuSitesRepositoryProvider = Provider<GosuSitesRepository>((ref) {
  return GosuSitesRepository(
    userId: () => ref.read(authControllerProvider)?.id ?? '',
  );
});

/// 카카오 주소 검색 (Edge Function `kakao-local`).
final kakaoLocalClientProvider = Provider<KakaoLocalClient>((ref) {
  return KakaoLocalClient(
    userId: () => ref.read(authControllerProvider)?.id ?? '',
  );
});

/// 홈페이지 문의 건수 (오늘 접수 · 접수중 · 지연 · 취소 사유 미기록).
final gosuSiteCountsProvider = FutureProvider.autoDispose<GosuSiteCounts>((
  ref,
) {
  return ref.read(gosuSitesRepositoryProvider).fetchCounts();
});

/// 기간 홈페이지 문의 접수 건수 (금일 접수 타일에 전화 접수와 합산). (fromYmd, toYmdInclusive)
final gosuSiteReceivedCountProvider = FutureProvider.autoDispose
    .family<int, (String, String)>((ref, range) {
      return ref
          .read(gosuSitesRepositoryProvider)
          .countReceivedBetween(range.$1, range.$2);
    });

/// 기간 홈페이지 문의 업데이트 건수 (금일 업데이트 타일에 전화와 합산). (fromYmd, toYmdInclusive)
final gosuSiteUpdatedCountProvider = FutureProvider.autoDispose
    .family<int, (String, String)>((ref, range) {
      return ref
          .read(gosuSitesRepositoryProvider)
          .countUpdatedBetween(range.$1, range.$2);
    });

/// 종료 전 홈페이지 문의 건수 (팔로업중 타일에 전화와 합산).
final gosuSiteOpenCountProvider = FutureProvider.autoDispose<int>((ref) {
  return ref.read(gosuSitesRepositoryProvider).countOpen();
});

final usageRepositoryProvider = Provider<UsageRepository>((ref) {
  return UsageRepository();
});

/// 본사일반 일정 저장소. 대구지사는 `scheduleRepositoryProvider(ScheduleBranch.daegu)`.
final generalScheduleRepositoryProvider = Provider<GeneralScheduleRepository>((
  ref,
) {
  return GeneralScheduleRepository(
    ref.watch(appDependenciesProvider),
    // default branch = headOffice
  );
});

final b2UploadRepositoryProvider = Provider<B2UploadRepository>((ref) {
  return B2UploadRepository(
    ref.watch(appDependenciesProvider),
    userId: () => ref.read(authControllerProvider)?.id ?? '',
  );
});

final aiExtractorServiceProvider = Provider<AiExtractorService>((ref) {
  final deps = ref.watch(appDependenciesProvider);
  return AiExtractorService(cardOcrBaseUrl: () => deps.coadHomeBaseUrl);
});

final businessCardRepositoryProvider = Provider<BusinessCardRepository>((ref) {
  return BusinessCardRepository();
});

final businessLicenseRepositoryProvider = Provider<BusinessLicenseRepository>((
  ref,
) {
  return BusinessLicenseRepository();
});

final supportCallLogRepositoryProvider = Provider<SupportCallLogRepository>((
  ref,
) {
  return SupportCallLogRepository();
});

final supportUnitPriceRepositoryProvider = Provider<SupportUnitPriceRepository>(
  (ref) {
    return SupportUnitPriceRepository();
  },
);

final supportAsQuoteRepositoryProvider = Provider<SupportAsQuoteRepository>((
  ref,
) {
  return SupportAsQuoteRepository(client: supportSupabaseClient());
});

final supportAsVisitTeamRepositoryProvider =
    Provider<SupportAsVisitTeamRepository>((ref) {
      return SupportAsVisitTeamRepository();
    });

final mesRepositoryProvider = Provider<MesRepository>((ref) {
  return MesRepository(ref.watch(appDependenciesProvider));
});

final assistantRepositoryProvider = Provider<AssistantRepository>((ref) {
  return AssistantRepository();
});
