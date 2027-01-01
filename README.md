# Black Panther Client

Launcher Minecrafta. Główny profil to Minecraft 1.21.11 z Fabric i naszymi modami, a obok możesz mieć profile z innymi wersjami i modpackami. Launcher sam pobiera grę, Javę i mod do logowania, a potem sam się aktualizuje.

Strona klienta: https://donromek.github.io/Black-Panther-Client/ (pliki w `docs`). Numer wersji i listę zmian bierze sama z `zmiany.json`. Angielskie opisy zmian dopisz w `docs/zmiany-en.json`; wersja bez nich pokaże się po polsku. Są tam też krótkie filmy: [HUD](https://donromek.github.io/Black-Panther-Client/#hud), [radar](https://donromek.github.io/Black-Panther-Client/#radar) i [multikonta](https://donromek.github.io/Black-Panther-Client/#multikonta).

## Jak zacząć

1. Kliknij **Code**, potem **Download ZIP** i rozpakuj cały folder w miejscu, w którym możesz zapisywać pliki (np. Dokumenty).
2. Uruchom `Black Panther.exe` i kliknij **Graj**. Dopóki gra się nie włączy, w tym miejscu jest przycisk **Anuluj**: przerywa pobieranie i start, a pobrane pliki zostają.
3. W menu Minecrafta zaloguj się kontem Microsoft przez In-Game Account Switcher. Następnym razem gra sama zaloguje się na ostatnio używane konto.

W zakładce **Ustawienia** przycisk **Skrót na pulpicie i w menu Start** pozwala włączać launcher bez otwierania folderu. Do paska zadań przypniesz go tak: kliknij jego ikonę na pasku prawym przyciskiem i wybierz **Przypnij do paska zadań**. Folder z launcherem musi zostać na dysku, bo tam jest gra.

## Język i FPS

- **Język launchera i gry** zmienisz w **Ustawieniach**: polski, angielski, niemiecki, hiszpański, francuski, ukraiński i czeski. Rzadsze komunikaty w językach innych niż polski są po angielsku. Gra dostaje ten język przy najbliższym uruchomieniu; jeśli potem wybierzesz inny w samej grze, zostanie. Menu Black Panther w grze jest w tych samych siedmiu językach, a Black Panther Miner po polsku i angielsku. Tłumaczenia leżą w plikach `tlo/jezyk-*.txt`.
- **Zwiększ FPS** w **Ustawieniach** sprawdza procesor, pamięć i kartę graficzną, a potem dobiera ustawienia gry, zawsze pod jak najwięcej klatek. Mocniejszy komputer dostaje tylko większy zasięg widzenia. Graczy zawsze widać z największej odległości (500%). Po paru minutach grania launcher pokazuje średni FPS przed zmianą i po niej. **Cofnij** przywraca poprzednie ustawienia. Pomiar zostaje na Twoim komputerze.

## Profile i modpacki

Zakładka **Profile**, przycisk **Nowy profil**:

- **Własny profil**: wersja gry od 1.7.10 wzwyż i mod loader (Vanilla, Fabric, Quilt, NeoForge albo Forge, zależnie od wersji).
- **Modpack z Modrinth**: wyszukaj paczkę i wybierz jej wersję.
- **Z pliku**: paczka `.mrpack` zapisana na dysku.

Przycisk **Eksport** przy profilu zapisuje jego włączone mody jako plik `.mrpack` do wysłania innym. W środku nie ma kont, światów ani ustawień.

Przycisk **Kod** kopiuje tekst, z którego znajomy zrobi taki sam profil: **Nowy profil**, **Z pliku lub kodu**. Kod zawiera wersję gry, loader i mody z Modrinth. Nic nie trafia na żaden serwer.

Do nowego profilu z Fabric na inną wersję gry launcher sam dodaje mody na więcej FPS (Sodium, Lithium i inne). Wyłączysz to przełącznikiem przy tworzeniu profilu.

Każdy profil ma osobne mody i światy. Ustawienia gry, sterowanie, HUD, moduły i serwery są takie same w głównym profilu i w każdym innym z klientem Black Panther: zmienisz coś w jednym, a będzie wszędzie. Konta z In-Game Account Switchera (Minecraft 1.18.2 i nowszy) i paczki zasobów są wspólne: raz dodane konto działa w każdym profilu i w multikontach, a paczki leżą w jednym folderze `game/resourcepacks`. Tylko modpacki mają własne paczki. Radar, HUD i tła Black Panther działają tylko na Minecrafcie 1.21.11 z Fabric. Czysty Minecraft (Vanilla) oraz wersje bez moda do logowania pozwalają grać tylko w trybie jednoosobowym.

## Przenosiny z innego launchera

W zakładce **Profile** wybierz profil, do którego mają trafić dane, i kliknij **Przenieś z innego launchera**. Launcher sam znajdzie zwykłego Minecrafta, Modrinth App, Lunar Client, CurseForge, Prism Launcher, MultiMC, PolyMC, ATLauncher, GDLauncher i TLauncher, a inny folder wskażesz ręcznie.

- Skopiujesz światy, mody, paczki zasobów, shadery, listę serwerów i ustawienia gry. Oryginały zostają na miejscu.
- Mody w innej wersji gry launcher zamienia na pasujące z Modrinth i dokłada potrzebne biblioteki. Te bez pasującej wersji zostają w starym launcherze, a na końcu widzisz ich listę. Ustawienia modów się nie przenoszą.
- Konta nie są przenoszone.
- Świat o tej samej nazwie dostanie dopisek (2), a obecne paczki i serwery zostaną bez zmian. Przed zmianą ustawień i listy serwerów powstaje kopia.
- Światów z nowszej wersji gry launcher nie kopiuje, bo starsza ich nie otworzy.

## Multikonta

Wbudowany profil **Multikonta** pozwala włączyć tę samą grę kilka razy naraz i małym kosztem.

1. W zakładce **Profile** wybierz **Multikonta**.
2. Kliknij **Włącz konto 1**, a potem kolejne numery. Plusem nad przyciskiem wybierzesz, ile kont ma się włączyć po kolei. Następne rusza dopiero, gdy poprzednie się wczyta. Launcher zostaje otwarty, a pierwsze cztery okna ustawia w rogach ekranu.
3. W każdym oknie wybierz raz inne konto Microsoft. Następnym razem okno z tym samym numerem samo się na nie zaloguje.
4. Kafelki na stronie **Start** pokazują nick i stan każdego konta. Kliknięcie włącza konto albo pokazuje jego grę.

- Ten profil ma mody zmniejszające zużycie komputera, kopanie, autosprint i fullbright, bez radaru, HUD i animowanych teł.
- Sterowanie, dźwięki, czat, lista serwerów i ustawienia Black Panther Minera przechodzą z głównego profilu, gdy włączasz konto. To, co zmienisz w samym koncie, zostaje, dopóki nie zmienisz tego samego w głównym profilu. Grafika i paczki zasobów nie przechodzą, żeby konta zużywały mało.
- Okno, w którym grasz, ma do 60 klatek na sekundę, okna w tle 3 (we wspólnym oknie 5), a zminimalizowane nie są rysowane. Zasięg widzenia to 2 chunki, więcej ustawisz w opcjach gry.
- Okno, które jest w tle, po chwili oddaje niepotrzebną pamięć RAM. Zostaje jej wtedy zwykle kilkaset MB na konto. Reszta trafia do pliku wymiany Windows, więc na dużo kont zostaw kilkanaście GB wolnego dysku systemowego. Naraz możesz mieć do 16 kont. Każde konto może użyć do 2 GB pamięci na dane gry, ale zajmuje tyle tylko wtedy, gdy naprawdę potrzebuje. Limit zmienisz w **Ustawieniach**, gdy wybrany jest ten profil.
- Każde konto ma **autosprint** i **fullbright**, oba od razu włączone. Klawisze do ich przełączania ustawisz w sterowaniu gry.
- Każde konto ma też **Black Panther Miner**: **K** otwiera panel, a **L** włącza i zatrzymuje kopanie. Kopie również wtedy, gdy okno jest w tle.
- **Farmienie** włączysz w **Ustawieniach**, w części **Na własną odpowiedzialność**, gdy wszystkie konta są zamknięte. Potem w zakładce **Konsola** wpisz roślinę po angielsku i kliknij **Zbieraj i sadź**. Wszystkie włączone konta szukają dojrzałych, niszczą je, podnoszą i sadzą nowe, aż klikniesz **Zatrzymaj**.
  - Działa z `nether_wart`, `wheat`, `carrots`, `potatoes`, `beetroots`, `sweet_berries`, `sugar_cane`, `cactus`, `bamboo`, `melon` i `pumpkin`. Trzcina, kaktus, bambus, arbuzy i dynie odrastają same, więc konta ich nie sadzą.
  - Postaw konta blisko farmy. Omijają lawę i przepaście, ale nie otwierają drzwi, nie jedzą i nie opróżniają plecaka.
- Obok multikont możesz mieć włączony główny profil. Ma pierwszeństwo do procesora.
- W grze **Alt + numer** przełącza na konto o tym numerze (**Alt + 0** to konto 10), a **Alt + ~** na następne. Nie trzeba wychodzić klawiszem Windows. Bez wspólnego okna launcher musi zostać otwarty.
- Konto, które się wywali albo zawiesi, launcher włącza od nowa i wraca nim na serwer. Po trzech awariach z rzędu przestaje, a powód jest w podpowiedzi kafelka. Launcher musi być otwarty, a kopanie i farmienie włączasz potem ponownie. Wyłączysz to w **Ustawieniach**.
- Kafelek pokazuje, ile RAM-u i procesora bierze konto. Najbardziej obciążające jest pomarańczowe.
- **Grupy** nad kafelkami dzielą konta, np. na kopacze i farmę. Gdy grupa jest wybrana, przycisk startu, konsola, wejście i wyjście z serwera oraz farmienie dotyczą tylko jej.
- **Tryb oszczędny** sprawia, że konta w tle nic nie rysują, a dalej grają. Po najechaniu myszą okno znowu widać.
- Krzyżyk na kafelku zamyka jedno konto, także zawieszone (kafelek pisze wtedy **zawieszone**). Kliknij kafelek, żeby włączyć je od nowa.
- **Konsolę kont** też włączysz w **Ustawieniach**, w części **Na własną odpowiedzialność**. W zakładce **Konsola** i na dole wspólnego okna wysyła ten sam czat, komendę (np. `/warp afk`) albo wejście na serwer na wszystkie włączone konta naraz. Czat i komendy dostają tylko konta, które są już na serwerze, a **Wejdź na serwer** omija konta już połączone. **Wyjdź z serwera** wyprowadza wszystkie naraz do menu gry. Jeśli serwer odrzuci kilka wejść jednocześnie, odrzucone konta spróbują jeszcze raz, co 5 sekund jedno. Konsola pisze, które konta weszły, a które nie i dlaczego. Paczkę zasobów serwera przyjmują same. W zakładce jest też historia wysłanych rzeczy, bez haseł z `/login` i `/register`.
- Paczka zasobów pobrana z serwera na jednym koncie jest gotowa dla kolejnych, które potem włączysz.
- **Podsumowanie sesji** na stronie **Start** pokazuje dla każdego konta, ile działało, ile było na serwerze, ile razy z niego wypadło i ile wykopał Black Panther Miner.
- **Powiadomienia na Discordzie:** w **Ustawieniach** wklej adres webhooka ze swojego kanału (ustawienia kanału, Integracje, Webhooki) i kliknij **Wyślij próbę**. Gdy konto wypadnie z serwera albo gra się wywali, launcher napisze tam numer i nick konta, serwer i powód. Launcher musi być wtedy otwarty. Adresu webhooka nikomu nie pokazuj, bo każdy, kto go ma, może pisać na tym kanale.
- Niektóre serwery zabraniają gry na kilku kontach naraz. Sprawdź regulamin.

## Mody

- **Twoje mody** to mody dodane przez Ciebie, z krótkim objaśnieniem każdego. Launcher sprawdza na Modrinth, czy są nowe stabilne wersje, i aktualizuje je dopiero po Twojej zgodzie. Stare pliki trafiają do folderu `mods-zastapione`.
- **Mody Black Panther Client** tworzą klienta i aktualizują się same razem z launcherem.
- **Dodaj z Modrinth** wyszukuje mody pasujące do wybranego profilu i dokłada potrzebne biblioteki.
- Przyciski **Paczki zasobów** i **Shadery** nad listą działają tak samo: dodasz je z Modrinth albo z pliku, włączysz, zaktualizujesz i usuniesz (do Kosza). Stare wersje trafiają do folderu `paczki-zastapione`. Naraz działa jeden shader i potrzebny jest do tego mod Iris, który launcher sam proponuje.

## W grze

- **Prawy Shift** otwiera menu Black Panther: moduły HUD (FPS, TPS, ping, zbroja, efekty mikstur z czasem, tablica wyników, cooldowny i inne), przełączniki modów, tła i wygląd.
- **Układanie HUD:** otwórz czat i kliknij prawym przyciskiem w dowolne miejsce, żeby dodać tam moduł. Moduły są w trzech zakładkach, a listę przewijasz kółkiem. Moduł przeciągniesz lewym przyciskiem, a rozmiar zmienisz, ciągnąc za róg, jak okno na komputerze. Prawy przycisk na module otwiera ustawienia i usuwanie.
- **Radar** pokazuje znajomych, którzy są online, na ekranie i na liście po lewej. W zakładce Radar włączysz koordynaty przy znacznikach i na liście oraz ustawisz ich rozmiar. Cały radar włączysz i wyłączysz też klawiszem: ustaw go w zakładce Radar, pozycja **Klawisz radaru**.
- **Pinezka:** klawisz **G** zaznacza miejsce, na które patrzysz. Przez 12 sekund widzą je znajomi z radaru, którzy są na tym samym serwerze. Klawisz zmienisz w ustawieniach sterowania.
- **Lepszy czat** łączy powtórzone wiadomości, na przykład (x4). W otwartym czacie **Ctrl+F** szuka, a **Ctrl** i kliknięcie kopiuje wiadomość.
- W menu pod prawym Shiftem zacznij pisać, żeby znaleźć moduł.
- **Układy HUD** (zakładka Moduły, ikona warstw): gotowe układy PvP, Kopanie i Budowanie oraz własne. Przełączysz je klawiszem, a kodem przekażesz znajomemu.
- Rozmiar główek, strzałek, podpisów i listy znajomych zmienisz suwakami w ustawieniach radaru.
- **Duże bitwy** (zakładka Moduły, PvP) włączają się same, gdy wokół jest co najmniej 15 graczy, i dają więcej FPS. Gracze rysują się bez zmian i z tej samej odległości. Znikają tylko: połysk zaklęć dalej niż 8 bloków, cząsteczki uderzeń dalej niż 12, przedmioty na ziemi dalej niż 20 oraz cienie.
- **Pod duele i tiery** (zakładka Moduły, PvP), wszystko domyślnie wyłączone: **Szybkie kryształy** znikają od razu po uderzeniu, **Szybkie trafienia** pokazują mignięcie i dźwięk ciosu bez czekania na serwer (tylko na graczach, same ciosy się nie zmieniają), **Stan tarczy** koloruje ją na zielono, gdy blokuje, i na czerwono, gdy jest zbita, **Zużyte totemy** widać przy nicku przeciwnika, a **Trzęsienie ekranu** osłabisz suwakiem. W zakładce HUD **Płynność** pokazuje 1% low i liczbę przycięć z ostatniej minuty. Sprawdź regulamin serwera albo tierlisty, zanim je włączysz.
- **Profil Tiery** (launcher, zakładka Profile) to osobny profil bez autoclickera, kopacza i farmienia. Ustawienia, HUD, serwery, konta i paczki zasobów ma wspólne z głównym profilem.
- **Autoclicker** włączysz w launcherze, w **Ustawieniach**, w części **Na własną odpowiedzialność**, gdy gra jest zamknięta. W grze trzymaj **R** razem z lewym (12-14 kliknięć na sekundę) albo prawym przyciskiem myszy (50). Suwakiem ustawisz do 100. Po puszczeniu **R** przestaje klikać, a **F8** całkiem go wyłącza. Lewy klika też na blokach, a zwykłe kopanie przywrócisz opcją **Na blokach kop normalnie**. Klawisze, tempo i kopanie bez trzymania myszy zmienisz pod prawym Shiftem, **Mody**, **Autoclicker**. Nie klika w ekwipunku i innych oknach. Wiele serwerów go zabrania. Tam, gdzie broń ma czas odnowienia (Minecraft 1.9 i nowsze), szybkie klikanie osłabia ciosy.
- **Waypointy** (prawy Shift, zakładka Waypointy): wpisz nazwę i koordynaty albo kliknij **Tu stoję**. W świecie zobaczysz znacznik z nazwą i odległością. Kliknij waypoint na liście, żeby go zmienić, oko go chowa, a X usuwa. Każdy świat i serwer ma osobną listę, a znacznik widać tylko w wymiarze, w którym powstał.
- W zakładce Waypointy przycisk **Opcje** zmienia rozmiar pinezki i napisów, widoczność, zasięg i słup światła. Klawisz **U** dodaje waypoint tam, gdzie stoisz (zmienisz go w sterowaniu gry).
- **Moduły** mają zakładki HUD, PvP, Utility i Wizualne. W PvP są m.in. combo, zasięg (widać go kilka sekund po trafieniu), liczniki totemów, pereł, złotych jabłek i strzał oraz dźwięk, cząsteczki i kolor trafienia. W Wizualnych: Fullbright, niski ogień, obrys bloku, położenie ręki, pora dnia, ukrywanie deszczu i animacji totemu.
- **Waypoint śmierci** sam zaznacza, gdzie zginąłeś. Zostają trzy ostatnie. Wyłączysz go w zakładce Utility.
- **Blokada Q** (Utility) nie pozwala wyrzucić przedmiotu z wybranych miejsc paska, a **Ukryty nick** pokazuje na Twoim ekranie inny nick zamiast Twojego, np. na nagraniach. Własny wpiszesz w ustawieniach tego kafelka.
- **Muzyka** (zakładka Moduły, na początku wyłączona): okładka, tytuł, wykonawca i pasek utworu, który gra na komputerze, np. w Spotify albo przeglądarce. Czyta to z Windowsa 10 lub 11 skrypt `muzyka.ps1`, tylko przy włączonym module i grze uruchomionej z launchera. Nic nie wysyła do internetu.
- **Celownik** (zakładka Moduły, PvP): w **Prosty** ustawisz kształt, rozmiar, kolor, krycie i obrys, w **Gotowe** wybierzesz jeden z 18 wzorów, a w **Rysuj** zrobisz własny na siatce 15 na 15. Lewy przycisk rysuje, prawy zmazuje, a **Lustro** powtarza kreskę po obu stronach. Celownik może mieć inny kolor, gdy celujesz w gracza albo moba. Ikonami obok zakładek skopiujesz i wkleisz kod celownika. Włączenie go wyłącza celownik z moda Custom Crosshair.
- **Motion blur** (zakładka Moduły, Wizualne) rozmywa świat przy szybkim ruchu, a HUD zostawia ostry. Siłę zmienisz w ustawieniach kafelka.
- **Nick Pinger** (zakładka Moduły, Utility): ping i żółty nick, gdy ktoś napisze Twój nick na czacie.
- **Alarm zbroi** ostrzega, gdy część zbroi ma mało wytrzymałości. Próg i dźwięk ustawisz w jego ustawieniach.
- **Fullbright** i **Cooldowny** są na początku wyłączone. Oba włączysz w zakładce Moduły, a Fullbright także własnym klawiszem ze sterowania. Cooldowny ustawisz pionowo albo poziomo.
- Przytrzymaj **C**, żeby przybliżyć obraz. Najedź na shulkera z wciśniętym **Shift**, żeby zobaczyć, co ma w środku.
- W paczce są też mody dające więcej FPS: Sodium, Lithium, FerriteCore, ImmediatelyFast, EntityCulling, BadOptimizations, MoreCulling, ModernFix i Ixeris. Jeśli masz już własną wersję któregoś z nich, launcher jej nie rusza.
- **Wygląd** zmienia styl HUD (Nowy albo Klasyczny), rozmiar menu, HUD i interfejsu gry, kolor akcentu, krycie oraz animacje.
- **Znaczek i peleryna** (Wizualne): gracze klienta widzą u siebie małą panterę przy nicku i fioletową pelerynę. W tym celu gra co kilka minut pyta serwer radaru, kto z graczy na serwerze ma klienta. Lista graczy nie jest tam zapisywana, a po wyłączeniu znaczka gra o nic nie pyta i nikt Cię nie widzi. Peleryna z konta Minecraft ma pierwszeństwo.
- Animowane tło ekranu głównego, listy światów i listy serwerów zmienisz przyciskiem **Zmień tło**. Własne obrazy wrzuć do `game/tla`, a ich ostrość ustawisz suwakiem.
- Black Panther Miner i autosprint mogą łamać regulamin niektórych serwerów. Sprawdź go, zanim ich użyjesz.

## Znajomi i czas gry

- Strona startowa pokazuje, którzy znajomi z radaru teraz grają. Widać tylko osoby, które też Cię dodały, bez ich pozycji i serwera. Żeby to działało, wejdź raz na serwer na swoim koncie z włączonym radarem. Launcher pamięta to przez 30 dni od ostatniego grania.
- **Skiny:** zakładka zapisuje skiny z nicku gracza albo z pliku PNG. Przycisk Załóż przekazuje skin grze, a ona zmienia go w Mojang na koncie, na którym grasz. Launcher nie zna Twojego logowania.
- **Kolor launchera** (fioletowy albo limonkowy) zmienisz w Ustawieniach.
- **Czas gry** liczy się osobno dla każdego profilu, bez multikont. Kliknij go na stronie startowej, żeby zobaczyć szczegóły. Dane są tylko na Twoim komputerze, w pliku `czas-gry.json`.
- Wykresy w tym oknie pokazują ostatnie 7 i 30 dni.

## Serwery

Nad przyciskiem **Graj** dodasz ulubione serwery. Launcher co 30 sekund sprawdza, czy działają i ile osób gra. Kliknij serwer, a gra się włączy. Zaloguj się w niej na konto, a sama wejdzie na serwer. Lista jest w profilach z modami Black Panther, bez Multikont.

**Wykres** obok pokazuje, ile osób średnio gra o każdej godzinie, z ostatnich 14 dni. Launcher zapisuje to tylko wtedy, gdy jest otwarty na stronie Start, w pliku `serwery-historia.json`.

## Zrzuty ekranu i kopia zapasowa

- **Zrzuty** pokazuje zrzuty ekranu z wybranego profilu. **Kopiuj** wkłada obraz do schowka, więc wkleisz go na Discordzie przez Ctrl+V.
- **Naprawa**, część **Kopia zapasowa**: **Zrób kopię** zapisuje światy, ustawienia gry i modów oraz listę serwerów profilu w folderze `kopie`. Zapisanych kont i samych modów w niej nie ma.
- **Przywróć** wczytuje wybraną kopię. To, co zastąpi, znajdziesz potem w folderze gry, w `przed-przywroceniem`.

## Gdy gra się wywali

Launcher otworzy się sam i napisze, co się stało i co z tym zrobić. **Kopiuj raport** kopiuje opis awarii bez nicków, czatu, adresów serwerów i koordynatów. Ostatnią awarię obejrzysz też w zakładce **Naprawa**, przycisk **Wyjaśnij ostatni crash**.

Gdy gra działa, ale coś jest nie tak, kliknij **Coś nie działa** w zakładce **Naprawa**. Raport ma opis komputera, listę modów i koniec logu, bez nicków, czatu, adresów serwerów i koordynatów. Launcher sam go nigdzie nie wysyła.

Przed startem gry na Fabric launcher sprawdza też, czy mody się nie wykluczają i czy niczego im nie brakuje.

## Aktualizacje

Launcher przy każdym włączeniu porównuje swoje pliki z tym repo i pobiera tylko zmienione. Nasze mody to pliki `.jar` w folderze `mods`. Pozostałe są wypisane w `mods.json` i launcher pobiera je prosto od autorów z Modrinth.

Po aktualizacji launcher raz pokazuje, co się zmieniło. Listę bierze z `zmiany.json`: przy każdej nowej wersji dopisz ją na początku pliku, z numerem, datą i zmianami.

## Skąd są tła i czcionka

Pantera to zdjęcie [Black Panther](https://commons.wikimedia.org/wiki/File:Black_Panther.JPG), autor: Rute Martins, [Leoa's Photography](https://www.leoa.co.za), licencja [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Wycięliśmy ją z tła, przyciemniliśmy i ożywiliśmy, a przerobione obrazy i film (`tlo/pantera.*`, `tlo/oczy.jpg`, `docs/pantera.webp`, `docs/oczy.webp`, `docs/launcher.webp`, `docs/podglad.jpg` oraz tło w modach) są na tej samej licencji. Nocne ulice to filmy z [Pexels](https://www.pexels.com/license/). Czcionki to [Inter](https://rsms.me/inter/) w grze i [Chakra Petch](https://fonts.google.com/specimen/Chakra+Petch), obie na licencji OFL, jej treść leży w folderze `tlo`. Część ikon w grze pochodzi z [Lucide](https://lucide.dev/license) (licencja ISC).

## Licencja

Skrypty launchera (`BlackPanther.ps1`, `awarie.ps1`, `discord.ps1` i `muzyka.ps1`) są na licencji GNU GPL w wersji 3, jej treść leży w pliku [LICENSE](LICENSE).

Licencja nie obejmuje pozostałych plików, w tym Black Panther Miner (wszelkie prawa zastrzeżone), innych plików `.jar` w folderze `mods`, `Black Panther.exe` oraz teł i czcionki z folderu `tlo`, które mają własne licencje.
