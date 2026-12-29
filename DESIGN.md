# Vidya Saarthi — Official Design System (`DESIGN.md`)

> Single source of truth for Windows Desktop, Android Mobile, and Web UI. Follow these rules on every screen and component to prevent visual drift or AI-slop patterns.

## 1. Color Palette
- **Primary Canvas:** `#0B141A` (Scaffold background)
- **Elevated Surface / Panel:** `#0E1B22` / `#151E2A`
- **Card / Input Fill:** `#172229`
- **Primary Accent:** `#00D9A5` / `#00A884` (Teal — active selections, verified, primary actions)
- **Semantic Accents:**
  - **Gold (`#FBBF24`):** Donation mode, Advance alerts, Due warnings
  - **Rose (`#FF6B8B`):** Penalty / Fine mode
  - **Red (`#EF4444`):** Overdue / Blocked / Validation errors
- **Forbidden:** Purple-blue gradients, neon glowing shadows, low-contrast text on colored surfaces.

## 2. Typography & Iconography
- **Font Family:** `Segoe UI` (system fallback on Android/Web).
- **Icons:** Use unified Material Rounded icons (`Icons.*_rounded`) across all production Flutter widgets. Never use raw emojis as UI icons.
- **Currency & Numbers:** Always render rupees with `₹` and integer-paise exact math via `WindowsCalculationEngine`.

## 3. Layout, Spacing & Responsiveness
- **Card Padding:** `14px`–`16px` standard; `12px`–`14px` border radius.
- **No Cards-Inside-Cards Clutter:** Keep at most 1 container nesting level inside panels.
- **Overflow Protection:** Wrap dynamic multi-button rows and badge lists in `Flexible` + `Wrap` with `TextOverflow.ellipsis` so layouts never overflow at **375px** (mobile), **768px** (tablet), or **1280px+** (desktop).
- **State Clarity:** Inactive panels dim cleanly (`opacity: 0.38`, `IgnorePointer`), and every list provides a clean `EmptyStateCard`.

## 4. Motion & Interaction Standards
- **Search Inputs:** `300ms` debounce via `SearchDebouncer`.
- **Loading:** `SkeletonHandoff` respecting `MediaQuery.maybeDisableAnimationsOf(context)`.
- **Safety Confirmations:** Confirm dialogs required for Payments, Donations, Rewards (`+1M`/`+2M`), Bulk Reminders, and Admin Void.
- **Duplicate Protection:** Guard financial submissions with `IdempotencyGuard`.
