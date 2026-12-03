# AI eval sonuçları (2026-12-03 · saat-kontrolu)

Model: `claude-haiku-5-5`

## Duplicate kararı

53 çift (31 aynı, 22 farklı). Akışta: SQL eşiğinin altında 13, otomatik 1, Claude'a giden 39.

| Karar | Precision | Recall | F1 | Doğruluk | TP/FP/FN/TN | Hata |
|---|---|---|---|---|---|---|
| Claude (tüm çiftler) | %100 | %100 | %100 | %100 | 31/0/0/22 | 0 |
| Claude (yalnızca belirsizler) | %100 | %100 | %100 | %100 | 24/0/0/15 | 0 |
| Üretim akışı (eşik + otomatik + Claude) | %100 | %81 | %89 | %89 | 25/0/6/22 | 0 |

<details><summary>Yanlış kararlar</summary>

| A | B | Gerçek | Claude | Akış (aşama, benzerlik) |
|---|---|---|---|---|
| İzmir Devlet Senfoni Orkestrası 27 Kasım 2026 Konseri | İDSO - Florian Uhlig | aynı | aynı | farklı (sql_reject, 0.014) |
| TRIO VECANDO KONSERİ | Can Çakmur, Veriko Tchumburidze ve Dorukhan Doruk Oda Müziği Konseri | aynı | aynı | farklı (sql_reject, 0.182) |
| JAVADOFF - We Don't Say I Love You | Javadoff İlk Kez Türkiye'de | aynı | aynı | farklı (sql_reject, 0.245) |
| İzmir Devlet Senfoni Orkestrası 18 Aralık 2026 Konseri | İDSO: Igor Pikayzen & Emin Güven Yaşlıçam | aynı | aynı | farklı (sql_reject, 0.011) |
| İzmir Oda Orkestrası Konseri | Beethoven Yaylı Çalgılar Dörtlüsü Serisi | aynı | aynı | farklı (sql_reject, 0.045) |
| Bir Sikkenin Yüzünde Amazonların İzinde | Arkeolog Nur Kokum ile Amazonlar Söyleşisi | aynı | aynı | farklı (sql_reject, 0.162) |

</details>

_Hata: API/şema hatası; karar 'farklı' sayılır (üretimde de birleştirme yapılmaz)._

_API çağrısı: 0, önbellekten: 53, token (yeni): 0 girdi / 0 çıktı_
