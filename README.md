# QuestLootBar

Ein schlankes World-of-Warcraft-Addon (Classic) zur **übersichtlichen Anzeige offener Questziele** als kompakte Icon-Leiste im aktuellen Gebiet – mit automatischer Questie-Integration über ein **Strategy Pattern** und sauberem Fallback auf Blizzard-APIs.

---

## Features

- **Kompakte Icon-Leiste:** Zeigt Sammelgegenstände, Objekte und optional Kill-Ziele (`monster`) aus aktiven Quests in einem 5-spaltigen Raster direkt auf dem Bildschirm.
- **Strategy Pattern für Item- & Icon-Auflösung:**
  - **Auto (`auto`):** Nutzt automatisch **Questie** (`QuestieDB`), sobald es installiert und aktiv ist, und fällt bei fehlenden Treffern auf Blizzard-APIs zurück (`CompositeItemStrategy`).
  - **Questie (`questie`):** Bevorzugt Questie-Daten (mit automatischem Fallback auf Native, falls Questie nicht geladen ist).
  - **Native (`native`):** Verwendet ausschließlich Blizzard-APIs (`C_Item`, `C_QuestLog`) und Item-Links/Namen.
- **Gebietsbezogene Filterung:**
  - Mit **Questie:** Prüft anhand von `QuestieDB` und `ZoneDB`, ob Quest-Ziele in der Nähe des Spielers liegen (`MAX_DISTANCE`).
  - Ohne **Questie:** Nutzt `C_QuestLog.IsOnMap`, Questlog-Header und Textabgleich als Fallback.
- **Fortschritt & Darstellung:**
  - Zeigt den aktuellen Zähler (`cur/req`) direkt auf jedem Icon.
  - Abgeschlossene Ziele werden automatisch ausgegraut und mit grünem Zähler markiert.
  - Unrelevante Zieltypen (`reputation`, `money`, `log`, `event`, `aura`) werden ausgeblendet.
- **Interaktive Bedienung & Tooltips:**
  - **Hover-Tooltip:** Zeigt Item-/Zielname, Questtitel, Typ (`Item`, `Objekt`, `Gegner`) sowie den Fortschritt.
  - **Linksklick:** Öffnet die zugehörige Quest im Questlog.
  - **Shift + Linksklick halten:** Verschiebt die Leiste frei über den Bildschirm (Position wird gespeichert).
- **Persistente Speicherung:** Position, Kill-Ziel-Filter und gewählte Strategie werden in `MyQuestLootBarDB` gespeichert.
- **Performant & sicher:** Combat-Lockdown-Schutz (Updates werden im Kampf gepuffert und bei `PLAYER_REGEN_ENABLED` nachgeholt) sowie sichere `pcall`-Wrapper für externe und Blizzard-APIs.

---

## Projektstruktur

Das Addon nutzt einen gemeinsamen Namespace (`local addonName, ns = ...`) und trennt Verantwortlichkeiten in klare Module:

- `MyQuestLootBar.toc` – Metadaten, `SavedVariables`, `OptionalDeps: Questie` und Ladereihenfolge
- `Strategies\ItemStrategy.lua` – `NativeItemStrategy`, `QuestieItemStrategy`, `CompositeItemStrategy` und Factory
- `UI\ObjectiveButtons.lua` – Button-Pool, Tooltip, Darstellung und Drag-Delegation
- `Core\QuestLootBar.lua` – Hauptklasse, DB-Verwaltung, Events, Update-Kette und Combat-Schutz
- `MyQuestLootBar.lua` – Einstiegspunkt, Slash-Commands (`/qlb`) und Instanziierung

---

## Installation

1. Erstelle im Addon-Verzeichnis deines WoW-Clients einen Ordner namens `MyQuestLootBar`:
   ```text
   World of Warcraft/<flavor>/Interface/AddOns/MyQuestLootBar/
   ```
2. Lege die Dateien mit passender Ordnerstruktur darin ab:
   - `MyQuestLootBar.toc`
   - `MyQuestLootBar.lua`
   - `Strategies\ItemStrategy.lua`
   - `UI\ObjectiveButtons.lua`
   - `Core\QuestLootBar.lua`
   - `README.md` (optional)
3. Starte WoW neu oder führe im Spiel `/reload` aus.

---

## Nutzung

- **Kill-Ziele (Monster) ein- / ausblenden:**
  ```text
  /qlb kills
  ```
  *(Alternativ: `/qlb monster` oder `/qlb mobs`)*
- **Strategie manuell umschalten:**
  ```text
  /qlb strategy auto
  /qlb strategy questie
  /qlb strategy native
  ```
- **Debug-Ausgabe für eine Quest aktivieren / deaktivieren:**
  ```text
  /qlb debug <questID>
  /qlb debug off
  ```
- **Leiste verschieben:** Halte **Shift + Linksklick** auf der Leiste (oder auf einem Icon) gedrückt und ziehe sie an die gewünschte Position.

---

## Hinweise zur Kompatibilität

Das Addon ist für **WoW Classic (Interface 16001)** ausgelegt. **Questie** ist eine optionale Abhängigkeit (`## OptionalDeps: Questie`): Ist Questie installiert, wird es automatisch für Icons und Gebietsnähe genutzt; ohne Questie läuft das Addon rein nativ, wobei die Gebietsfilterung in einzelnen Zonen weniger präzise sein kann.

---

## Lizenz

Zur freien persönlichen Nutzung und Anpassung.