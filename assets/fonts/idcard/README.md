# Global ID Card fonts

Bundled font files originate from https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl. Each new family has its original OFL.txt; font bytes are unmodified. Existing DejaVu Sans and Noto Bengali/Devanagari assets are reused. Legacy IDs serif and mono resolve to Caladea and Cousine respectively instead of platform-dependent generic names. Other proprietary Word fonts are not redistributed. Cascadia Code is included under Microsoft's OFL licence. Static families without dedicated weight/style files may use Flutter synthetic style; variable axis, raster/PDF and physical print fidelity must be verified before release.

The compact font menu uses the Flutter MenuAnchor pattern researched in Flutter Quill (https://github.com/singerdmx/flutter-quill/blob/e880534f8750072c879fecd72ada72d0902bc5e8/lib/src/toolbar/buttons/font_family_button.dart, MIT). This implementation uses Saarthi mapping state rather than a Quill controller, with independently authored search and recent font controls.

Compatibility: do not publish templates containing new IDs until compatible Windows/other consumers are deployed. The older manifest allowlist rejects unknown font IDs. No production template migration is performed here.

- Cousine (`mono`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/cousine
- Arimo (`arimo`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/arimo
- Cascadia Code (`cascadia-code`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/cascadiacode
- Carlito (`carlito`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/carlito
- Caladea (`serif`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/caladea
- Roboto (`roboto`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/roboto
- Roboto Mono (`roboto-mono`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/robotomono
- Open Sans (`open-sans`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/opensans
- Poppins (`poppins`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/poppins
- Montserrat (`montserrat`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/montserrat
- Lora (`lora`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/lora
- Anton (`anton`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/anton
- Abril Fatface (`abril-fatface`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/abrilfatface
- Pacifico (`pacifico`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/pacifico
- Lobster (`lobster`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/lobster
- Bungee (`bungee`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/bungee
- Oswald (`oswald`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/oswald
- Raleway (`raleway`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/raleway
- Great Vibes (`great-vibes`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/greatvibes
- Dancing Script (`dancing-script`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/dancingscript
- Black Ops One (`black-ops-one`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/blackopsone
- Fredoka (`fredoka`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/fredoka
- Amiri (`amiri`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/amiri
- Libre Baskerville (`libre-baskerville`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/librebaskerville
- Lexend (`lexend`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/lexend
- Comfortaa (`comfortaa`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/comfortaa
- Exo 2 (`exo-2`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/exo2
- Playfair Display (`playfair-display`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/playfairdisplay
- Cinzel (`cinzel`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/cinzel
- Teko (`teko`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/teko
- Yanone Kaffeesatz (`yanone`): https://github.com/google/fonts/tree/5026800714d07231937d92eb4cceabf06e05d74e/ofl/yanonekaffeesatz
