;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../epistemic-tlb-slab.ss")

(export epistemic-tlb-slab-feature EnableEpistemicTlbSlab)

(.def epistemic-tlb-slab-feature
  feature: 'epistemic-tlb-slab
  implementation: 'pure-gambit-still-slab-five-lane-fwht-seqlock-tlb
  (EpistemicTlbSlab. := EpistemicTlbSlab.)
  (epistemic-tlb-slab-create := epistemic-tlb-slab-create)
  (fwht-hamming-distance := fwht-hamming-distance)
  (tlb-dual-anchor-pass? := tlb-dual-anchor-pass?)
  (shrink-trust-radius := shrink-trust-radius)
  (epistemic-tlb-install! := epistemic-tlb-install!)
  (epistemic-tlb-probe-slot := epistemic-tlb-probe-slot)
  (epistemic-tlb-record-hit! := epistemic-tlb-record-hit!)
  (epistemic-tlb-record-counterexample! := epistemic-tlb-record-counterexample!)
  (epistemic-tlb-invalidate-cone! := epistemic-tlb-invalidate-cone!)
  (epistemic-tlb-subsumption-gc! := epistemic-tlb-subsumption-gc!))

(def (EnableEpistemicTlbSlab (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-tlb-slab := epistemic-tlb-slab-feature)))
