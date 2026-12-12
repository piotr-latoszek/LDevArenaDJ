# LDev Arena DJ

Natywna aplikacja macOS (Swift, SwiftUI, AVAudioEngine) do obsługi muzycznej meczów. Działa lokalnie, bez internetu.

## Uruchomienie
`~/Desktop/LDev Arena DJ.app` — podwójne kliknięcie. Przy pierwszym uruchomieniu tworzy projekt
`~/Music/LDev Arena DJ/Mój projekt.ldarena`; później zawsze otwiera ostatni projekt.

Przebudowa ze źródeł: `./build.sh` (Command Line Tools wystarczą, Xcode nie jest potrzebny).
Test automatyczny: `swift build -c release --product ArenaStress && .build/release/ArenaStress --n=1000`.

## Przygotowanie przed meczem (tryb EDYCJA)
1. Przeciągnij pliki (MP3, WAV, AIFF, M4A/AAC, FLAC, CAF) na pad albo na playlistę po prawej.
   Można przeciągnąć cały folder. Pliki są **kopiowane do projektu** (folder `audio/`).
2. Kliknij pad, aby go edytować: nazwa, kolor, głośność, fragment (uchwyty na wykresie fali), „Odsłuchaj”.
   Prawy klik na padzie: zamiana miejscami, wyczyszczenie.
3. Sprawdź w nagłówku „Bufory gotowe N/N” — wszystko zdekodowane do RAM.
4. Wybierz wyjście audio (menu z głośnikiem) i naciśnij **Test audio** (lewy, prawy, oba kanały).
   Opcjonalnie: menu wyjścia → „Pomiar opóźnienia” na docelowym sprzęcie.
5. **⌘L — blokada (tryb MECZ)**. W trybie meczu kliknięcie padu odtwarza, edycja i import są zablokowane,
   a zamknięcie aplikacji wymaga potwierdzenia.

### Zestawy padów i pady stałe
Pasek **ZESTAW** nad padami przełącza zestawy (kliknięcie albo **← / →**, także w trybie meczu;
przełączenie nie przerywa grającego utworu). **+ Nowy zestaw** dodaje pusty zestaw, prawy klik na nazwie
zestawu: zmiana nazwy, usunięcie. Prawy klik na padzie → „Przypnij — stały we wszystkich zestawach”:
taki pad (ikona pinezki) jest ten sam w każdym zestawie. Bufory wszystkich zestawów są w RAM,
więc pierwszy klik w nowym zestawie gra od razu.

Projekt zapisuje się automatycznie po każdej zmianie. ⇧⌘S tworzy kopię projektu razem z muzyką
(np. na pendrive jako zapas), ⌘O otwiera projekt (folder `.ldarena`).

## Skróty (lewa ręka)
| Klawisz | Akcja |
|---|---|
| Q W E R / A S D F / Z X C V | pady 1–12 (układ jak siatka padów) |
| 1 … 0, -, = | pady 1–12 |
| **Spacja / Esc** | **STOP natychmiast** (Esc działa nawet w polu tekstowym) |
| T | fade-out do pauzy: utwór cichnie i czeka (przycisk „WZNÓW”); pady grają normalnie, **G** wznawia go od tego miejsca |
| G | pauza / wznów (wznawia też utwór wyciszony przez T; STOP kasuje wszystko) |
| B | przyciszenie na czas mówienia: krótko = włącz/wyłącz, przytrzymaj = tylko na czas trzymania |
| N | playlista: start / następny utwór |
| ← / → | poprzedni / następny zestaw padów (pady stałe zostają) |
| ⌘L | blokada edycji (tryb meczu) |
| ⌘T | test wyjścia audio |

Pady i przyciski konsoli reagują już na **wciśnięcie** (nie na puszczenie).

## Zasady odtwarzania
- Jednocześnie gra jeden dźwięk: nowy pad/utwór startuje natychmiast, poprzedni jest wyciszany w 40 ms.
- Ponowne naciśnięcie tego samego padu odtwarza go od początku.
- Krótkie fragmenty (≤ 90 s) są w całości zdekodowane do RAM. Dłuższe mają 20 s bufora startowego w RAM,
  reszta jest dekodowana w tle w trakcie grania.
- Playlista z włączonym „Auto” sama przechodzi do kolejnego utworu. Pad przerywa playlistę; N wznawia od następnego.
- Odłączenie/zmiana urządzenia audio: silnik restartuje się sam (komunikat u góry), trzeba ponownie nacisnąć pad.

## Struktura projektu
```
Mecz.ldarena/
  project.json   # pady, playlisty, ustawienia
  audio/         # kopie plików muzycznych
```
