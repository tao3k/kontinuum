;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../epistemic-slab-packstore.ss")

(export epistemic-slab-packstore-feature EnableEpistemicSlabPackStore)

(.def epistemic-slab-packstore-feature
  feature: 'epistemic-slab-packstore
  implementation: 'alternating-dual-superblock-provenance-slab-packstore
  (EpistemicSlabPackStore. := EpistemicSlabPackStore.)
  (epistemic-provenance-seal-create := epistemic-provenance-seal-create)
  (epistemic-provenance-seal-equal? := epistemic-provenance-seal-equal?)
  (epistemic-slab-validate-words-unboxed? := epistemic-slab-validate-words-unboxed?)
  (epistemic-slab-store-read-superblock := epistemic-slab-store-read-superblock)
  (epistemic-slab-store-next-disk-gen := epistemic-slab-store-next-disk-gen)
  (epistemic-slab-store-commit-raw! := epistemic-slab-store-commit-raw!)
  (epistemic-slab-store-commit! := epistemic-slab-store-commit!)
  (epistemic-slab-store-hydrate-raw := epistemic-slab-store-hydrate-raw)
  (epistemic-slab-store-hydrate := epistemic-slab-store-hydrate))

(def (EnableEpistemicSlabPackStore (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-slab-packstore := epistemic-slab-packstore-feature)))
