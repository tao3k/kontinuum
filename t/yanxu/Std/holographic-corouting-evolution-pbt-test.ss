;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Property-Based Test Suite for:
;;;   1. `HCPA-1a / 1b`: `EMUU-KV` x `S2` Plane-0 `<= 128 B` Holographic
;;;      Lookahead Co-Routing overlap dominance, `DRed` zero-zombie fence,
;;;      dual-epoch exactness, and Base-Core `[0 .. baseCoreCap)` protection;
;;;   2. `HCPA-2a / 2b` & `Dim V`: Zero-serialization in-process live `LeanPoo`
;;;      `attestDigest` TOCTOU lock, `1/5` `closePending` selective
;;;      recertification, turn-quiescent atomic Seqlock swap (`0` mid-wave
;;;      tearing), strict wave reduction, SRAM ceiling, and open rule registry;
;;;   3. `TMBP-1..2`: 200-trial `CEGAR` progressive `MSB -> LSB` bitplane
;;;      exact winner preservation & 4-axis multiplicative compound roofline;
;;;   4. Portable `S-Tile-Lang` AST emission (`Metal / CUDA / Ascend`) for
;;;      `mg_holo_coroute_s2_prefetch_gate` & `mg_persistent_superwave_ordered_epilogue`;
;;;   5. Unified multi-dimension EDVM closed-loop composition across live
;;;      `(emmu +sgpt-plasticity)`, `(emmu +epistemic-federation)` (`32 MiB`
;;;      C11 staging ring), `(emmu +holographic-evolution)`, and Lake-locked
;;;      `FormalProofKernelCap.`.

(import :std/test
        (only-in :clan/poo/object .o .ref)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
                 dock-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
                 install-native-leanpoo-proof-kernel-capability!)
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-insert-block!
                 sgpt-page-table-rebuild-balls!)
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-federation
                 +fed-env-magic+
                 +fed-abi-version+
                 +fed-sort-universal+
                 +fed-kind-utf8-ast-lemma+
                 make-fed-envelope-hdr)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/objects
                 sgpt-plasticity-runtime-create
                 sgpt-plasticity-runtime-page-table
                 sgpt-plasticity-runtime-install-morphism!
                 sgpt-plasticity-runtime-fork-cone!
                 sgpt-plasticity-runtime-stage-cone!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-federation/objects
                 epistemic-federation-runtime-create
                 epistemic-federation-runtime-close!
                 epistemic-federation-send-envelope!)
        :tao3k/kontinuum/runtime/emmu-kv/features/holographic-evolution/types
        :tao3k/kontinuum/runtime/emmu-kv/features/holographic-evolution/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/holographic-evolution/interface
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/holographic-superwave-tiles
                 emit-holographic-superwave-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects
                 MetalTileLowering.
                 CudaTileLowering.
                 AscendTileLowering.))

(export holographic-corouting-evolution-pbt-test)

(def (%lcg-next st)
  (bitwise-and (+ (* st 1103515245) 12345) #x3fffffff))

(def (%make-proposal id tag zero-ulp? cand-w base-w cand-sram sram-cap
                     risk tau changed-mask ipc-bytes canon-str
                     (digest-override #f))
  (let ((dig (or digest-override (superwave-compute-canonical-digest canon-str))))
    (make-superwave-candidate-proposal
      id tag zero-ulp? cand-w base-w cand-sram sram-cap
      risk tau changed-mask ipc-bytes dig canon-str)))

(def holographic-corouting-evolution-pbt-test
  (test-suite "Holographic Co-Routing & Proof-Carrying Online Super-Wave Evolution PBT"

    (test-case "1. HCPA-1a/1b: 100-trial overlap dominance, DRed zero-zombie, dual-epoch & Base-Core fence"
      ;; 100 randomized overlap latency trials: corouted < divorced whenever compute > 0 & dma > 0
      (let lp ((i 0) (st 918273))
        (when (< i 100)
          (let* ((st1  (%lcg-next st))
                 (comp (+ 10 (modulo st1 1000)))
                 (st2  (%lcg-next st1))
                 (pdma (+ 10 (modulo st2 1000)))
                 (st3  (%lcg-next st2))
                 (rdma (modulo st3 200))
                 (div  (holo-divorced-reactive-wall-us comp pdma rdma))
                 (cor  (holo-corouted-wall-us comp pdma rdma))
                 (sav  (holo-overlap-savings-us comp pdma rdma)))
            (check (< cor div) => #t)
            (check sav => (min comp pdma))
            (lp (+ i 1) st3))))
      ;; HCPA-1b fences: DRed, modelEpoch, plasticityEpoch, Plane-0 <= 128B, Base-Core [0..16)
      (let ((idx (holo-index-create 3 2 16 64)))
        ;; Valid dynamic slot (>= 16)
        (holo-index-register-hologram! idx 101 '(7 19) 64 262144 20)
        ;; Red-team probe: Base-Core encroachment (slot 4 < 16)
        (holo-index-register-hologram! idx 102 '(1 2) 64 262144 4)
        ;; Red-team probe: oversized Plane-0 header (256 B > 128 B)
        (holo-index-register-hologram! idx 103 '(8 9) 256 262144 22)
        ;; Red-team probe: stale plasticity epoch (1 != 2)
        (holo-index-register-hologram! idx 104 '(11 12) 64 262144 24 3 1)
        ;; Valid then DRed-retracted clause
        (holo-index-register-hologram! idx 105 '(14 15) 96 262144 26)
        (check (holo-index-dred-retract-clause! idx 105) => #t)
        (let ((plan (holo-index-plan-lookahead-prefetches!
                      idx '(101 102 103 104 105) 420 360 40)))
          (check (length (holo-corouting-plan-admitted-descriptors plan)) => 1)
          (check (holo-prefetch-descriptor-clause-id
                   (car (holo-corouting-plan-admitted-descriptors plan))) => 101)
          (check (holo-corouting-plan-rejected-zombies plan) => 1)
          (check (holo-corouting-plan-rejected-stale-epoch plan) => 1)
          (check (holo-corouting-plan-rejected-base-core plan) => 1)
          (check (holo-corouting-plan-rejected-oversized plan) => 1)
          (check (holo-corouting-plan-divorced-wall-us plan) => 820)
          (check (holo-corouting-plan-corouted-wall-us plan) => 460)
          (check (holo-corouting-plan-saved-wall-us plan) => 360)
          (check (holo-corouting-plan-staged-total-bytes plan) => 262144))))

    (test-case "2. HCPA-2/3 & Dim V: live LeanPoo TOCTOU lock, 1/5 closePending, quiescent Seqlock & open rules"
      (install-native-leanpoo-proof-kernel-capability!)
      (let ((cat (superwave-catalog-create 'baseline-layer 12 131072)))
        ;; (a) TOCTOU mutated candidate digest MUST fail closed
        (let* ((p-toctou (%make-proposal 1 'fused-8w #t 8 12 98304 180224 40 105
                                         +holo-obl-bit-coroute-env+ 0
                                         "superwave:fused-8w:sram=98304"
                                         "000000000000000000000000deadbeef"))
               (v-toctou (superwave-catalog-propose-and-swap! cat p-toctou)))
          (check (superwave-swap-verdict-admitted? v-toctou) => #f)
          (check (superwave-swap-verdict-reason v-toctou) => 'toctou-or-ipc-rejected))
        ;; (b) Non-zero IPC serialization bytes MUST fail closed
        (let* ((p-ipc (%make-proposal 2 'fused-8w #t 8 12 98304 180224 40 105
                                      +holo-obl-bit-coroute-env+ 512
                                      "superwave:fused-8w:sram=98304"))
               (v-ipc (superwave-catalog-propose-and-swap! cat p-ipc)))
          (check (superwave-swap-verdict-admitted? v-ipc) => #f)
          (check (superwave-swap-verdict-reason v-ipc) => 'toctou-or-ipc-rejected))
        ;; (c) Non-quiescent mid-wave swap (`inFlightGpuWaves > 0`) MUST fail closed
        (check (superwave-catalog-enter-wave! cat) => 1)
        (let* ((p-mid (%make-proposal 3 'fused-8w #t 8 12 98304 180224 40 105
                                      +holo-obl-bit-coroute-env+ 0
                                      "superwave:fused-8w:sram=98304"))
               (v-mid (superwave-catalog-propose-and-swap! cat p-mid)))
          (check (superwave-swap-verdict-admitted? v-mid) => #f)
          (check (superwave-swap-verdict-reason v-mid) => 'midwave-non-quiescent-rejected))
        (check (superwave-catalog-exit-wave! cat) => 0)
        ;; (d) Non-improving wave count (12 >= 12) & SRAM overflow & risk > 105 MUST fail closed
        (let ((v-reg (superwave-catalog-propose-and-swap!
                       cat (%make-proposal 4 'same-12w #t 12 12 98304 180224 40 105
                                           +holo-obl-bit-coroute-env+ 0 "superwave:same-12w")))
              (v-sram (superwave-catalog-propose-and-swap!
                        cat (%make-proposal 5 'big-sram #t 8 12 200000 180224 40 105
                                            +holo-obl-bit-coroute-env+ 0 "superwave:big-sram")))
              (v-risk (superwave-catalog-propose-and-swap!
                        cat (%make-proposal 6 'high-risk #t 8 12 98304 180224 106 105
                                            +holo-obl-bit-coroute-env+ 0 "superwave:high-risk"))))
          (check (superwave-swap-verdict-admitted? v-reg) => #f)
          (check (superwave-swap-verdict-admitted? v-sram) => #f)
          (check (superwave-swap-verdict-admitted? v-risk) => #f))
        ;; (e) Valid quiescent swap: live LeanPoo attestDigest + 1/5 selective closePending
        (let* ((p-ok (%make-proposal 7 'fused-persistent-8w #t 8 12 98304 180224 38 105
                                     +holo-obl-bit-coroute-env+ 0
                                     "superwave:fused-persistent-8w:sram=98304"))
               (v-ok (superwave-catalog-propose-and-swap! cat p-ok))
               (ent  (superwave-catalog-read-consistent cat)))
          (check (superwave-swap-verdict-admitted? v-ok) => #t)
          (check (superwave-swap-verdict-reason v-ok) => 'committed)
          (check (superwave-swap-verdict-pending-mask v-ok) => +holo-obl-bit-coroute-env+)
          (check (superwave-swap-verdict-recert-mask v-ok) => +holo-full-obligation-mask+)
          (check (superwave-swap-verdict-seqlock-gen v-ok) => 2)
          (check (superwave-catalog-entry-recipe-tag ent) => 'fused-persistent-8w)
          (check (superwave-catalog-entry-active-waves ent) => 8)
          (check (superwave-catalog-entry-generation ent) => 1))
        ;; (f) Open extensible custom evolution rule registration
        (check (superwave-catalog-register-rule!
                 cat 'bank-aligned-sram
                 (lambda (p) (= (modulo (superwave-candidate-proposal-candidate-sram p) 256) 0)))
               => #t)
        (check (and (memq 'bank-aligned-sram (superwave-catalog-registered-rules cat)) #t) => #t)
        ;; Unaligned SRAM rejected by custom rule; aligned 6-wave candidate admitted
        (let ((v-unaligned (superwave-catalog-propose-and-swap!
                             cat (%make-proposal 8 'unaligned-6w #t 6 8 90001 180224 35 105
                                                 +holo-obl-bit-coroute-env+ 0 "superwave:unaligned-6w")))
              (v-aligned (superwave-catalog-propose-and-swap!
                           cat (%make-proposal 9 'aligned-6w #t 6 8 90112 180224 35 105
                                               +holo-obl-bit-coroute-env+ 0 "superwave:aligned-6w"))))
          (check (superwave-swap-verdict-admitted? v-unaligned) => #f)
          (check (superwave-swap-verdict-admitted? v-aligned) => #t)
          (check (superwave-swap-verdict-active-waves v-aligned) => 6))))

    (test-case "3. TMBP-1..2: 200-trial CEGAR MSB->LSB exact winner & 4-axis compound roofline"
      ;; Needle flip witness (`TMBP-F2a`): msb 100 vs 99 with eps=2 escalates to LSB and picks 99
      (let-values (((w esc?) (cegar-progressive-select-winner 10 99 100 99 -2 2 2)))
        (check w => 99)
        (check esc? => #t))
      ;; Wide margin witness: certified MSB-only fast hit (0 LSB bytes read)
      (let-values (((w esc?) (cegar-progressive-select-winner 10 99 120 99 -2 2 2)))
        (check w => 10)
        (check esc? => #f))
      ;; 200 randomized trials: exact parity with full precision across ALL margins
      (let lp ((i 0) (st 55123))
        (when (< i 200)
          (let* ((st1  (%lcg-next st))
                 (mb   (- (modulo st1 200) 100))
                 (st2  (%lcg-next st1))
                 (mr   (- (modulo st2 200) 100))
                 (st3  (%lcg-next st2))
                 (eps  (modulo st3 15))
                 (span (+ (* 2 eps) 1))
                 (st4  (%lcg-next st3))
                 (lb   (- (modulo st4 span) eps))
                 (st5  (%lcg-next st4))
                 (lr   (- (modulo st5 span) eps))
                 (exact (if (< (+ mr lr) (+ mb lb)) 10 99)))
            (let-values (((w _esc?) (cegar-progressive-select-winner 10 99 mb mr lb lr eps)))
              (check w => exact))
            (lp (+ i 1) st5))))
      ;; 4-axis multiplicative compound roofline audit
      (let ((audit (compound-roofline-audit 8 4 1024 32 4096 1024)))
        (check (cdr (assq 'strict-dominance? audit)) => #t)
        (check (> (cdr (assq 'reduction-factor audit)) 1000.0) => #t)))

    (test-case "4. Portable S-Tile-Lang AST emission across Metal, CUDA, and Ascend"
      (for-each
        (lambda (lowering)
          (let ((asts (emit-holographic-superwave-tiles-ast lowering)))
            (check (length asts) => 2)
            (check (pair? (car asts)) => #t)
            (check (pair? (cadr asts)) => #t)))
        (list MetalTileLowering. CudaTileLowering. AscendTileLowering.)))

    (test-case "5. Unified Multi-Dimension Closed-Loop: SGPT + SI-Plasticity + Federation + Holographic Evolution"
      (install-native-leanpoo-proof-kernel-capability!)
      (dock-blind-interconnect-port-capability!)
      (reset-holographic-evolution-metrics!)
      (let* ((sgpt-rt (sgpt-plasticity-runtime-create 4 2))
             (pt      (sgpt-plasticity-runtime-page-table sgpt-rt))
             (key     #x22446688AACC)
             (fed-rt  (epistemic-federation-runtime-create
                        #x556677889900 #x2020 262144 key sgpt-runtime: sgpt-rt))
             (he-rt   (holographic-evolution-runtime-create
                        1 0 16 64 'baseline-edvm-wave 10 131072 sgpt-rt fed-rt)))
        (try
          ;; Populate SGPT pages & Plane-0 holograms
          (sgpt-page-table-insert-block!
            pt 201
            (f32vector 1.0 0.0 0.0 0.0) (f32vector 1.2 0.1 0.1 0.1)
            zone0-anchor?: #t payload: 'zone0-clause)
          (sgpt-page-table-insert-block!
            pt 202
            (f32vector 0.8 0.2 0.0 0.0) (f32vector 1.1 0.3 0.1 0.1)
            zone0-anchor?: #f payload: 'hot-clause)
          (sgpt-page-table-rebuild-balls! pt)
          (holographic-evolution-register-clause-hologram! he-rt 201 '(3 5) 64 262144 18)
          (holographic-evolution-register-clause-hologram! he-rt 202 '(9 12) 64 262144 22)
          ;; (a) SGPT page-fault resolve -> automatic HCPA-1 holographic co-routing overlap
          (let ((fp-miss #(9 9 9 9 9))
                (q       (f32vector 1.0 0.0 0.0 0.0)))
            (let-values (((mode pages plan)
                          (holographic-evolution-resolve-and-coroute!
                            he-rt '(201 202) 400 300 30 'miss-key fp-miss 'q q 10 10 1 0.5 8)))
              (check mode => 'sgpt-page-fault)
              (check (length pages) => 2)
              (check (length (holo-corouting-plan-admitted-descriptors plan)) => 2)
              (check (< (holo-corouting-plan-corouted-wall-us plan)
                        (holo-corouting-plan-divorced-wall-us plan)) => #t)))
          ;; (b) DRed defeat sync kills clause 202 across BOTH SGPT & Plane-0 holograms
          (check (holographic-evolution-dred-defeat-sync! he-rt 202) => #t)
          (let-values (((_mode _pages plan2)
                        (holographic-evolution-resolve-and-coroute!
                          he-rt '(201 202) 400 300 30)))
            (check (length (holo-corouting-plan-admitted-descriptors plan2)) => 1)
            (check (holo-corouting-plan-rejected-zombies plan2) => 1))
          ;; (c) SI-Plasticity consolidation via live LeanPoo bumps plasticityEpoch across both
          (let* ((cone (sgpt-plasticity-runtime-fork-cone! sgpt-rt 7))
                 (du   (make-f32vector 8 0.1))
                 (dv   (make-f32vector 8 0.1)))
            (sgpt-plasticity-runtime-stage-cone! sgpt-rt cone du dv 10)
            (let-values (((ok? new-ep _mask)
                          (holographic-evolution-consolidate-and-bump!
                            he-rt cone #t #t #t 30)))
              (check ok? => #t)
              (check new-ep => 2)))
          ;; Stale epoch-0 hologram 201 is now fenced automatically!
          (let-values (((_mode _pages plan3)
                        (holographic-evolution-resolve-and-coroute!
                          he-rt '(201) 400 300 30)))
            (check (length (holo-corouting-plan-admitted-descriptors plan3)) => 0)
            (check (holo-corouting-plan-rejected-stale-epoch plan3) => 1))
          ;; (d) L0 Morphism TLB short-circuit avoids GPU wake completely
          (let ((fp-hit #(1 0 1 1 0)))
            (sgpt-plasticity-runtime-install-morphism!
              sgpt-rt 'cached-lemma fp-hit 20 (lambda (x) (list 'short-circuit x)))
            (let-values (((mode val plan4)
                          (holographic-evolution-resolve-and-coroute!
                            he-rt '(201) 400 300 30 'cached-lemma fp-hit 'ok
                            (f32vector 1.0 0.0 0.0 0.0) 10 10 1 0.5 8)))
              (check mode => 'l0-morphism-hit)
              (check val => '(short-circuit ok))
              (check plan4 => #f)))
          ;; (e) Cross-arch federation cartridge over 32 MiB ring triggers quiescent Super-Wave swap
          (let* ((cartridge-bytes (string->utf8 "(superwave-evolve fused-7w 7 98304)"))
                 (plen (u8vector-length cartridge-bytes))
                 (hdr  (make-fed-envelope-hdr
                         +fed-env-magic+ +fed-abi-version+
                         +fed-sort-universal+ 1 +fed-kind-utf8-ast-lemma+ plen
                         #x99887766 #x4040 151936 1 25 #t #t 0 0 #b11))
                 (prop (%make-proposal 10 'federated-fused-7w #t 7 10 98304 180224 30 105
                                       +holo-obl-bit-coroute-env+ 0
                                       "superwave:federated-fused-7w:sram=98304")))
            (let-values (((lane off fbytes _tkt _st)
                          (epistemic-federation-send-envelope!
                            fed-rt 'peer-ascend 0 0 hdr cartridge-bytes 0 plen)))
              (check lane => 'primary-ring)
              (let ((v (holographic-evolution-federated-evolve-superwave!
                         he-rt lane off fbytes 'peer-ascend 15 5 500 #t 0 100 prop)))
                (check (superwave-swap-verdict-admitted? v) => #t)
                (check (superwave-swap-verdict-active-waves v) => 7)
                (check (superwave-catalog-entry-recipe-tag
                         (holographic-evolution-active-entry he-rt))
                       => 'federated-fused-7w))))
          (finally
            (epistemic-federation-runtime-close! fed-rt)))))

    (test-case "6. Yuanxu POO feature contract & 128B still-telemetry-sink audit"
      (let ((inst (EnableEmmuHolographicEvolution (.o base: #t))))
        (check (element? EmmuHolographicEvolutionFeatureContract inst) => #t)
        (check (procedure? (.ref Feature 'refine)) => #t)
        (check (list? (holographic-evolution-metrics)) => #t)
        (check (> (cdr (assq 'superwave-swaps-committed (holographic-evolution-metrics))) 0) => #t)))))
