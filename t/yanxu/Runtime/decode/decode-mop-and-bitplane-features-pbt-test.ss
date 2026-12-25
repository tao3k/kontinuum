;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority Yuanxu Feature & `:std/interface` verification suite for:
;;;   - `(decode +serving-regime-mop)`
;;;   - `(decode +structural-cone-spec)`
;;;   - `(decode +mcone-hole-mop)`
;;;   - `(decode +bitplane-fastweight)`

(import :std/test
        :std/interface
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/epistemic-collapse/interface
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/interface
                   (Feature ServingRegimeMopFeature))
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/interface
                   (Feature StructuralConeSpecFeature))
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/oracle
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/interface
                   (Feature MconeHoleMopFeature))
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/interface
                   (Feature BitplaneFastweightFeature))
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine srv-srm.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine srv-mhm.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop srv-bfm.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store srv-sfs.))

(export decode-mop-and-bitplane-features-pbt-test)

(def decode-mop-and-bitplane-features-pbt-test
  (test-suite "Decode MOP, Structural-Cone, M-Cone Hole & Bitplane-Fastweight Yuanxu Features"
    (test-case "Yuanxu EpistemicCollapse mounts all four extracted features"
      (let ((feats (.@ EpistemicCollapse features)))
        (check (and (memq 'serving-regime-mop feats) #t) => #t)
        (check (and (memq 'structural-cone-spec feats) #t) => #t)
        (check (and (memq 'mcone-hole-mop feats) #t) => #t)
        (check (and (memq 'bitplane-fastweight feats) #t) => #t)
        (check (.@ ServingRegimeMopFeature name) => 'serving-regime-mop)
        (check (.@ StructuralConeSpecFeature name) => 'structural-cone-spec)
        (check (.@ MconeHoleMopFeature name) => 'mcone-hole-mop)
        (check (.@ BitplaneFastweightFeature name) => 'bitplane-fastweight)))

    (test-case "(decode +serving-regime-mop) typed ServingRegimeEngineIface dispatch & adapter parity"
      (let ((eng (make-serving-regime-engine-iface)))
        (using (e eng :- ServingRegimeEngineIface)
          (let* ((sum-tool (make-request-signal-summary #t #f 0 #f #f #f 1 128 0.0 1))
                 (sum-code (make-request-signal-summary #f #f 2 #t #f #f 2 256 0.0 1))
                 (sum-cold (make-request-signal-summary #f #f 0 #f #f #t 1 64 0.7 1))
                 (reg-tool (e.classify-fast sum-tool))
                 (reg-code (e.classify-fast sum-code))
                 (reg-cold (e.classify-fast sum-cold))
                 (plan     (e.compile-plan reg-code '((recurrent-model? . #f) (max-sync-chunk . 16))))
                 (admit-ok (e.admit-wave? #f (make-wave-admission-request 64 1000 2000 1 3 3 #t)))
                 (admit-no (e.admit-wave? #f (make-wave-admission-request 64 1000 2000 1 2 3 #t)))
                 (diags    (e.diagnostics #f)))
            (check (.@ reg-tool regime-symbol) => 'tool-call)
            (check (.@ reg-code regime-symbol) => 'coding-edit)
            (check (.@ reg-cold regime-symbol) => 'cold-novelty)
            (check (turn-span-plan-regime-name plan) => 'coding-edit)
            (check (turn-span-plan-max-sync-chunk plan) => 16)
            (check admit-ok => #t)
            (check admit-no => #f)
            (check (pair? diags) => #t)
            (check (eq? DefaultSpanServingEngine. srv-srm.DefaultSpanServingEngine.) => #t)))))

    (test-case "(decode +structural-cone-spec) typed StructuralConeOracleIface & forced-span oracle"
      (let* ((bank (create-subturn-causal-cone-bank 16))
             (oif  (make-structural-cone-oracle-iface bank))
             (enc  (lambda (s)
                     (let ((n (string-length s)))
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i n) (reverse acc)
                           (lp (fx+ i 1) (cons (char->integer (string-ref s i)) acc)))))))
             (req  (list->hash-table
                     `(("messages" . (,(list->hash-table
                                         '(("role" . "system")
                                           ("content" . "You are a deterministic compiler assistant.")))))
                       ("response_format" . ,(list->hash-table
                                               `(("type" . "json_schema")
                                                 ("json_schema" . ,(list->hash-table
                                                                     `(("schema" . ,(list->hash-table
                                                                                      '(("required" . ("status" "score")))))))))))))))
        (using (sc oif :- StructuralConeOracleIface)
          (let* ((cones1 (sc.register-cones! req enc #f #f))
                 (cones2 (sc.register-cones! req enc #f #f))
                 (oracle (sc.compile-oracle req enc #f #f #f))
                 (out    (make-s32vector 32 0)))
            (check (length cones1) => 1)
            (check (length cones2) => 1)
            (check (SpanOracleIface? oracle) => #t)
            (using (so oracle :- SpanOracleIface)
              (let ((nf (so.probe-forced-span! 0 out 32)))
                (check (fx> nf 0) => #t)))
            (let ((stats (sc.bank-stats)))
              (check (cdr (assq 'reuses stats)) => 1))
            (check (pair? (sc.telemetry-snapshot)) => #t)))))

    (test-case "(decode +mcone-hole-mop) typed MconeHoleRegimeIface, non-interference & trace refinement"
      (let ((mif (make-mcone-hole-regime-iface)))
        (using (m mif :- MconeHoleRegimeIface)
          (let* ((dag (m.parse-template
                        "(def ({{HOLE:fn:identifier}} x) {{HOLE:body:sexp-body}})"
                        'coding-edit 2 32))
                 (bad (m.parse-template "(def ({{HOLE:unterminated" 'coding-edit 2 32))
                 (hs  (mcone-hole-dag-holes dag))
                 (h0  (vector-ref hs 0))
                 (h1  (vector-ref hs 1)))
            (check (mcone-hole-dag-non-interfering? dag) => #t)
            (check (mcone-hole-dag-non-interfering? bad) => #f)
            (check (m.certify-non-interference? hs) => #t)
            (check (m.verify-hole-contract MConeCodingEditRegime. h0 "fast_path") => #t)
            (check (m.verify-hole-contract MConeCodingEditRegime. h0 "bad space") => #f)
            (check (m.verify-hole-contract MConeCodingEditRegime. h1 "(+ x 1)") => #t)
            (check (m.verify-hole-contract MConeCodingEditRegime. h1 "(+ x 1") => #f)
            (check (m.admit-batch? #f (make-mcone-batch-admission-req 2 #t 2 2 #t 64 1000 2000 1)) => #t)
            (check (m.admit-batch? #f (make-mcone-batch-admission-req 2 #f 2 2 #t 64 1000 2000 1)) => #f)
            (check (eq? MConeHoleEngine. srv-mhm.MConeHoleEngine.) => #t))
          (let ((rec (make-mcone-trace-recorder-empty)))
            (record-mcone-trace-event! rec 'start-turn 2 1 #t)
            (record-mcone-trace-event! rec 'park-hole 0 1 #t)
            (record-mcone-trace-event! rec 'park-hole 1 1 #t)
            (record-mcone-trace-event! rec 'fire-coalesced-wave 2 1 #t)
            (record-mcone-trace-event! rec 'merge-close 0 0 #t)
            (let-values (((ok? steps reason) (verify-mcone-refinement-trace (mcone-trace-recorder-events rec))))
              (check ok? => #t)
              (check steps => 5)
              (check reason => 'ok))))))

    (test-case "(decode +bitplane-fastweight) typed BitplaneFastweightRegimeIface, anti-unifier & SEV store"
      (let* ((bif    (make-bitplane-fastweight-regime-iface))
             (pruner (make-interval-moe-pruner-iface))
             (probe-sep (make-msb-plane-probe "r1" 0 10 20 900 400 100 64 64 "ok"))
             (probe-amb (make-msb-plane-probe "r2" 0 10 20 500 450 100 64 64 "amb")))
        (using ((b bif :- BitplaneFastweightRegimeIface)
                (p pruner :- MoEIntervalPrunerIface))
          (check (b.select-precision ProgressiveColdRegime. probe-sep) => 'msb-only)
          (check (b.select-precision ProgressiveColdRegime. probe-amb) => 'lazy-lsb-upgrade)
          (let ((dec (p.prune-experts-interval 8 2 900 300 100)))
            (check (moe-prune-decision-pruned? dec) => #t)
            (check (moe-prune-decision-pruned-experts dec) => 6)
            (check (b.admit-moe-prune? ProgressiveColdRegime. dec) => #t))
          (check (eq? BitPlaneFastWeightEngine. srv-bfm.BitPlaneFastWeightEngine.) => #t)
          (check (eq? anti-unify-prompt-pair srv-sfs.anti-unify-prompt-pair) => #t))
        (let-values (((store-if store-raw) (make-symbolic-fastweight-store-iface)))
          (let ((rule (anti-unify-prompt-pair
                        "rename-rule" 'symbolic-fast-weight
                        "rename alpha to beta" "(rename alpha beta)"
                        "rename gamma to delta" "(rename gamma delta)"
                        1 1 4)))
            (check (symbolic-fast-weight-rule? rule) => #t)
            (using (st store-if :- SymbolicFastWeightStoreIface)
              (let ((self-rej (st.distill-rule! rule 7 7 #t))
                    (admitted (st.distill-rule! rule 1 2 #t)))
                (check (car self-rej) => #f)
                (check (car admitted) => #t)
                (check (st.rule-count) => 1)
                (let ((m (st.match-prompt "rename foo to bar" 'symbolic-fast-weight
                                          (fastweight-store-dred-epoch store-raw)
                                          (fastweight-store-invalidated-cone-mask store-raw))))
                  (check (fastweight-match-result? m) => #t)
                  (check (fastweight-match-result-instantiated-text m) => "(rename foo bar)"))
                (let ((inv-n (st.invalidate-cone! 2 4)))
                  (check inv-n => 1)
                  (check (st.match-prompt "rename foo to bar" 'symbolic-fast-weight
                                          (fastweight-store-dred-epoch store-raw)
                                          (fastweight-store-invalidated-cone-mask store-raw))
                         => #f))))))))))
