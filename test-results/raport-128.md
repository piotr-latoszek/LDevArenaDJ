# LDev Arena DJ — raport testu automatycznego
Data: 2026-12-11 21:34:21 +0000

## Przygotowanie plików testowych
  prawdziwy MP3 z dysku (utwór ok. 4 min)
  12 plików (WAV 16 bit, AIFF 24 bit, AAC/M4A, MP3; 22,05–96 kHz; mono/stereo; 0,6 s – 150 s)

## Bufory
  ✅ Wszystkie 16 utworów zdekodowane do RAM (16/16) w 0.48 s
  Bufory: 56 MB, proces: 67 MB
  pad 1: 01 gwizdek — 0.60 s, całość w RAM, 289 KB
  pad 2: 02 punkt — 2.50 s, całość w RAM, 1001 KB
  pad 3: 03 as — 4.00 s, całość w RAM, 1564 KB
  pad 4: 04 blok — 5.00 s, całość w RAM, 1939 KB
  pad 5: 05 czas — 8.00 s, całość w RAM, 3064 KB
  pad 6: 06 challenge — 1.20 s, całość w RAM, 514 KB
  pad 7: 07 set — 12.00 s, całość w RAM, 4564 KB
  pad 8: 08 mecz — 30.00 s, całość w RAM, 11314 KB
  pad 9: 09 kibice — 3.00 s, całość w RAM, 1189 KB
  pad 10: 10 dlugi — 150.00 s, bufor startowy 20.00 s + streaming, 7564 KB
  pad 11: 11 dlugi2 — 120.00 s, bufor startowy 20.00 s + streaming, 7564 KB
  pad 12: 12 prawdziwy MP3 — 244.04 s, bufor startowy 20.00 s + streaming, 7564 KB
  ✅ Długi utwór (150 s) ma bufor startowy + streaming
  ✅ Krótki dżingiel w całości w RAM

## Wyjście audio
  Urządzenie: Głośniki (MacBook Pro), 48000 Hz, bufor IO 128 ramek (2.67 ms)
  Deklarowana latencja urządzenia: 15.83 ms, safety offset: 1.54 ms
  ✅ Silnik audio działa
  ✅ Render notify aktywny (292 cykli)

## A. 300 kolejnych wywołań odtwarzania — pomiar opóźnienia
  Wywołanie → pierwsza próbka w buforze wyjściowym urządzenia (n=300):
    min 4.48 ms · mediana 5.70 ms · p95 6.32 ms · maks. 6.94 ms
    + deklarowana latencja sprzętowa 15.83 ms ⇒ szac. do głośnika: mediana 21.53 ms, maks. 22.77 ms
  ✅ Maksymalne opóźnienie programowe < 20 ms
  ⚠️ Maksymalne opóźnienie z deklarowaną latencją sprzętu < 20 ms — urządzenie „Głośniki (MacBook Pro)” samo deklaruje 15.83 ms latencji
    pad 1 (01 gwizdek): mediana 6.31 ms, maks. 6.94 ms
    pad 2 (02 punkt): mediana 5.78 ms, maks. 6.34 ms
    pad 3 (03 as): mediana 5.57 ms, maks. 6.31 ms
    pad 4 (04 blok): mediana 5.79 ms, maks. 6.32 ms
    pad 5 (05 czas): mediana 5.74 ms, maks. 6.31 ms
    pad 6 (06 challenge): mediana 5.75 ms, maks. 6.32 ms
    pad 7 (07 set): mediana 5.47 ms, maks. 6.27 ms
    pad 8 (08 mecz): mediana 5.75 ms, maks. 6.32 ms
    pad 9 (09 kibice): mediana 5.65 ms, maks. 6.21 ms
    pad 10 (10 dlugi): mediana 5.82 ms, maks. 6.31 ms
    pad 11 (11 dlugi2): mediana 5.68 ms, maks. 6.26 ms
    pad 12 (12 prawdziwy MP3): mediana 5.77 ms, maks. 6.33 ms
  Diagnostyka — wywołanie → callback renderu z dźwiękiem: mediana 1.45 ms, maks. 2.73 ms
  Czas samego wywołania triggerPad (wątek główny): mediana 64.04 µs, maks. 361.46 µs
  ✅ Brak pominiętych wyzwoleń (pominięte: 0)
  ✅ Zmierzono 300/300 wyzwoleń

## B. Szybkie przełączanie — 2000 wyzwoleń co 2–25 ms + losowe pauza/fade/przyciszenie
  … 1000 wyzwoleń
  ✅ Nigdy więcej niż 1 aktywny (słyszalny) dźwięk naraz (naruszenia: 0)
  Maks. jednocześnie: grające 1, wygaszane (40 ms) 4, pauza 1
  ✅ Wygaszane ogony (40 ms) ograniczone pulą 4 głosów (maks. 4)
  ✅ Po STOP cisza w ciągu 3.97 ms
  ✅ Po STOP wszystkie głosy wolne
  Pamięć procesu przed: 68 MB, po: 68 MB (zmiana 0.12 MB)
  ✅ Brak niekontrolowanego wzrostu pamięci (< 30 MB po 2000 wyzwoleniach ze streamingiem)
  Kolejne 1000 wyzwoleń: zmiana pamięci 0.23 MB
  ✅ Pamięć stabilna przy kolejnych seriach

## C. Streaming długiego utworu — ciągłość i koniec
  ✅ Fragment 12 s z bufora 2 s + streaming po 1 s
  ✅ Zdarzenie końca utworu dotarło
  ✅ Czas odtwarzania 12.02 s (oczekiwane 12 s)
  ✅ Ciągłość: 575998 ramek z dźwiękiem z 576000 (bez dziur)

## D. Skróty klawiaturowe i awaryjny STOP
  ✅ Klawisze Q W E R / A S D F / Z X C V uruchamiają pady 1–12 (12/12)
  ✅ Klawisze 1…0 - = uruchamiają pady 1–12 (12/12)
  ✅ Autopowtarzanie klawisza ignorowane
  ✅ ⌘+klawisz nie wyzwala padu (przekazany do menu)
  ✅ Spacja = STOP: wszystkie głosy zatrzymane natychmiast
  ✅ Spacja: cisza na wyjściu po 6.81 ms
  ✅ Esc = STOP: wszystkie głosy zatrzymane natychmiast
  ✅ Esc: cisza na wyjściu po 5.67 ms
  ✅ STOP działa także w pauzie
  ✅ STOP przerywa trwający fade-out
  ✅ G = pauza (czas stoi)
  ✅ G ponownie = wznowienie
  ✅ T = fade-out rozpoczęty
  ✅ Fade-out kończy się zatrzymaniem (0,5 s)
  ✅ B krótko = przyciszenie włączone (0.25)
  ✅ B ponownie = przyciszenie wyłączone
  ✅ B przytrzymane = przyciszenie tylko na czas trzymania
  ✅ N = start playlisty (utwór 1)
  ✅ N ponownie = następny utwór (2)

## E. Playlista — automatyczne przejście do następnego
  ✅ Kolejność 1 → 2 → 3 → 4 bez interwencji ([1, 0, 1, 2, 3])

## F. Zapis i ponowne otwarcie projektu
  ✅ Zapis project.json
  ✅ Wczytany projekt identyczny (pady, playlisty, ustawienia, fragmenty)
  ✅ Po ponownym otwarciu wszystkie bufory gotowe (16/16)
  ✅ Fragment zachowany (2.50 s z 2,5 s)
  ✅ „Zapisz jako” kopiuje muzykę (12 plików)
  ✅ Po „Zapisz jako” bufory gotowe z nowej lokalizacji
  ✅ Brakujący plik oznaczony jako błąd, pozostałe gotowe (15/16)

## G. Blokada edycji podczas meczu
  ✅ Import, usuwanie i edycja zablokowane
  ✅ Pady działają w trybie meczu

## Wynik
WSZYSTKIE TESTY ZALICZONE