import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../../events/application/events_providers.dart';
import '../../reminders/application/reminders_provider.dart';
import '../../reminders/domain/reminder_timing.dart';
import '../../saved/application/saved_providers.dart';
import '../domain/weekend_planner.dart';

/// Kullanıcının tercihlerine göre bu hafta sonu için önerilen planlar.
final weekendPlansProvider = FutureProvider.autoDispose<List<WeekendPlan>>((
  ref,
) async {
  final prefs =
      ref.watch(authControllerProvider).value?.preferences ??
      const UserPreferences();
  final events = await ref.watch(upcomingEventsProvider.future);
  return WeekendPlanner.suggest(events, prefs, ref.read(clockProvider)());
});

/// Seçilen planın sonucu: kaç etkinlik kaydedildi, kaç hatırlatıcı kuruldu.
class PlanOutcome {
  const PlanOutcome({
    required this.saved,
    required this.reminders,
    required this.permissionDenied,
  });

  /// Kayıtlılara yeni eklenen etkinlik sayısı (zaten kayıtlı olanlar hariç).
  final int saved;

  /// Kurulan hatırlatıcı sayısı (zaten kurulu olanlar hariç).
  final int reminders;

  /// Bildirim izni verilmediği için hatırlatıcı kurulamadı.
  final bool permissionDenied;
}

final weekendPlanActionsProvider = Provider<WeekendPlanActions>(
  WeekendPlanActions.new,
);

class WeekendPlanActions {
  WeekendPlanActions(this._ref);
  final Ref _ref;

  /// Plandaki etkinlikleri kaydeder ve her birine etkinlikten iki saat önce
  /// hatırlatıcı kurar. Önceden kayıtlı ya da hatırlatıcısı olan etkinliğe
  /// dokunulmaz. Bildirim izni yoksa etkinlikler yine kaydedilir.
  Future<PlanOutcome> choose(WeekendPlan plan) async {
    final repo = _ref.read(savedEventsRepositoryProvider);
    final savedIds = await repo.ids();
    var saved = 0;
    for (final event in plan.stops) {
      if (savedIds.contains(event.id)) continue;
      await repo.save(event);
      saved++;
    }
    _ref
      ..invalidate(savedIdsProvider)
      ..invalidate(savedEventsProvider);

    final now = _ref.read(clockProvider)();
    final existing = await _ref.read(remindersProvider.future);
    final reminders = _ref.read(remindersProvider.notifier);
    var set = 0;
    var denied = false;
    for (final event in plan.stops) {
      if (existing.containsKey(event.id)) continue;
      if (!ReminderTiming.canRemind(event, now)) continue;
      if (!await reminders.set(event, ReminderTiming.suggest(event, now))) {
        denied = true;
        break;
      }
      set++;
    }
    return PlanOutcome(saved: saved, reminders: set, permissionDenied: denied);
  }
}
