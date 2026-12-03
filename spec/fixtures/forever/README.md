# Forever client table fixtures

These CSVs are trimmed test data (a header line plus a handful of rows each)
from the wago.tools DB2 exports of Forever build 1.60.1.70959. They are not
complete tables; do not treat them as game truth.

`ItemXItemEffect.csv`, `ItemEffect.csv` and `SpellEffect.csv` keep the real
headers (build 1.60.1.71139) but their rows are invented: item 5201's effect
casts spell 9001, which creates item 5202 (Effect 24); items 5206 and 5207 share
an effect whose spell 9004 creates 5205; the other rows are ones convert drops
or that create nothing.

`installed/` holds these same CSVs run through `hwc.forever.convert` (the
installed store shape `{ columns, rows }`) plus a `.hwc-release.json`; its sha256
values are placeholders.
