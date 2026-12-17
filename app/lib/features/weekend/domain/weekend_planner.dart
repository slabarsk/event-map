import 'package:intl/intl.dart';

import '../../../core/catalog.dart';
import '../../auth/domain/app_user.dart';
import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';
import '../../events/domain/event_share.dart';
import '../../map/domain/map_filters.dart';

/// Hafta sonu için önerilen bir plan: çakışmayan birkaç etkinlik.
class WeekendPlan {
  const WeekendPlan({
    required this.title,
    required this.pitch,
    required this.stops,
  });

  /// "Sana göre", "Cebini yormayan", "Yeni bir şey dene".
  final String title;

  /// Planın neden önerildiği, tek satır.
  final String pitch;

  /// Başlangıç saatine göre sıralı etkinlikler.
  final List<MapEvent> stops;

  /// "Tamamı ücretsiz", "Kişi başı en az 450 ₺", tahmini fiyat varsa
  /// "(tahmini)". Fiyatı bilinmeyen etkinlik toplama katılmaz.
  String get costLine {
    if (stops.every((e) => e.isFree)) return 'Tamamı ücretsiz';
    final paid = stops.where((e) => !e.isFree);
    final known = [for (final e in paid) ?(e.priceMin ?? e.priceMax)];
    if (known.isEmpty) return 'Fiyatlar bilinmiyor';
    final total = known.fold<double>(0, (sum, p) => sum + p);
    final amount = NumberFormat.decimalPattern('tr').format(total.round());
    final estimated = paid.any((e) => e.priceStatus == PriceStatus.estimated);
    final missing = known.length < paid.length;
    return [
      'Kişi başı en az $amount ₺',
      if (estimated) '(tahmini)',
      if (missing) '+ fiyatı bilinmeyenler',
    ].join(' ');
  }
}

/// Hafta sonu planları cihazda, kurallarla üretilir: kullanıcının ilgi
/// alanları ve bütçesi, etkinliklerin saatleri. Sunucuya ya da modele
/// istek gitmez; aynı veriyle her zaman aynı planlar çıkar.
abstract final class WeekendPlanner {
  /// Bir plandaki en fazla etkinlik.
  static const maxStops = 3;

  /// Bir günde en fazla bu kadar etkinlik; plan hafta sonuna yayılsın.
  static const maxPerDay = 2;

  /// İki etkinlik arasında yol için bırakılan süre.
  static const travelGap = Duration(minutes: 30);

  /// En fazla üç plan: ilgi alanlarına göre, ücretsiz, yeni kategoriler.
  /// Aynı etkinliklerden oluşan planlar tekrar edilmez; boş plan çıkmaz.
  static List<WeekendPlan> suggest(
    Iterable<MapEvent> events,
    UserPreferences prefs,
    DateTime now,
  ) {
    final (from, to) = const MapFilters(date: MapDateFilter.weekend)
        .window(now);
    final interests = prefs.categories;
    final candidates = [
      for (final e in events)
        if (!e.startsAt.isBefore(from) &&
            (to == null || e.startsAt.isBefore(to)) &&
            _affordable(e, prefs))
          e,
    ]..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    if (candidates.isEmpty) return const [];

    int interestFirst(MapEvent a, MapEvent b) {
      final ai = interests.contains(a.category) ? 0 : 1;
      final bi = interests.contains(b.category) ? 0 : 1;
      return ai != bi ? ai - bi : a.startsAt.compareTo(b.startsAt);
    }

    final plans = <WeekendPlan>[];
    void add(String title, String pitch, List<MapEvent> stops) {
      if (stops.isEmpty) return;
      final ids = {for (final e in stops) e.id};
      final duplicate = plans.any(
        (p) =>
            p.stops.length == ids.length &&
            p.stops.every((e) => ids.contains(e.id)),
      );
      if (!duplicate) {
        plans.add(WeekendPlan(title: title, pitch: pitch, stops: stops));
      }
    }

    final mine = _build([...candidates]..sort(interestFirst));
    final liked = mine.where((e) => interests.contains(e.category)).toList();
    add(
      interests.isEmpty ? 'Hafta sonunun öne çıkanları' : 'Sana göre',
      interests.isEmpty
          ? 'Hafta sonu çakışmadan gidebileceğin etkinlikler.'
          : liked.isEmpty
          ? 'İlgi alanlarına uyan etkinlik yok; öne çıkanları seçtik.'
          : 'İlgi alanların önde: ${_labels(liked)}.',
      mine,
    );

    add(
      'Cebini yormayan',
      'Yalnızca ücretsiz etkinlikler.',
      _build(
        [
          for (final e in candidates)
            if (e.isFree) e,
        ]..sort(interestFirst),
      ),
    );

    final fresh = _build(
      [...candidates]..sort((a, b) {
        final an = interests.contains(a.category) ? 1 : 0;
        final bn = interests.contains(b.category) ? 1 : 0;
        return an != bn ? an - bn : a.startsAt.compareTo(b.startsAt);
      }),
      distinctCategories: true,
    );
    add(
      'Yeni bir şey dene',
      'Farklı türlerden bir karışım: ${_labels(fresh)}.',
      fresh,
    );
    return plans;
  }

  /// Sıralı adaylardan çakışmayan, güne yayılmış en fazla [maxStops]
  /// etkinlik seçer; sonuç başlangıç saatine göre sıralıdır.
  static List<MapEvent> _build(
    List<MapEvent> ordered, {
    bool distinctCategories = false,
  }) {
    final chosen = <MapEvent>[];
    final perDay = <DateTime, int>{};
    for (final e in ordered) {
      if (chosen.length == maxStops) break;
      final day = EventFormat.istanbulDayStart(e.startsAt);
      if ((perDay[day] ?? 0) >= maxPerDay) continue;
      if (distinctCategories && chosen.any((c) => c.category == e.category)) {
        continue;
      }
      if (chosen.any((c) => overlaps(c, e))) continue;
      chosen.add(e);
      perDay[day] = (perDay[day] ?? 0) + 1;
    }
    return chosen..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }

  /// Aralarında [travelGap] kadar boşluk kalmıyorsa çakışır. Bitişi
  /// bilinmeyen etkinlik takvimdeki gibi iki saat sayılır.
  static bool overlaps(MapEvent a, MapEvent b) =>
      a.startsAt.isBefore(EventShare.endOf(b).add(travelGap)) &&
      b.startsAt.isBefore(EventShare.endOf(a).add(travelGap));

  /// Tercihlerdeki bütçe: yalnızca ücretsiz ya da fiyat sınırı. Sınır
  /// varken fiyatı bilinmeyen etkinlik önerilmez (harita filtresi gibi).
  static bool _affordable(MapEvent e, UserPreferences prefs) {
    if (e.isFree) return true;
    if (prefs.freeOnly) return false;
    final cap = prefs.maxPrice;
    if (cap == null) return true;
    final price = e.priceMin ?? e.priceMax;
    return price != null && price <= cap;
  }

  /// Plandaki kategorilerin adları, plandaki sırayla ve tekrarsız.
  static String _labels(List<MapEvent> stops) =>
      {for (final e in stops) e.category}
          .map((id) => Catalog.category(id)?.label ?? id)
          .join(', ');
}
