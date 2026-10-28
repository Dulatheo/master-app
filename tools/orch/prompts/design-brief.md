Write a prompt for Claude Design, a tool that makes visual designs from a text brief. The human
will paste it there as is, so address Claude Design directly, in English, and make it
self-contained: it cannot see this repository.

Base it on the code, not on guesses: read the screens and models involved and
ios/MasterApp/MasterApp/DesignSystem/ first. Cover:
- the product in one line (an app for beauty-salon masters in Kazakhstan) and the screens to
  design: their purpose and the user's path through them;
- every state of each screen: empty, loading, error, typical data, a lot of data;
- the exact data each screen shows, taken from the real models;
- the existing visual language with its values: colors, typography, spacing, corner radii and
  components from DesignSystem, so the design reuses them instead of inventing a new style;
- constraints: iPhone first (iOS 16.4, SwiftUI) and Android (Material 3) must be able to match
  it; light and dark mode; copy in Russian, Kazakh and English, with room for the longest
  (often Kazakh);
- deliverables: one PNG per screen and state named <screen>-<state>[-dark].png, plus an HTML
  export if available, all in one zip.

Do not edit files. Answer with the prompt only, no preface.
