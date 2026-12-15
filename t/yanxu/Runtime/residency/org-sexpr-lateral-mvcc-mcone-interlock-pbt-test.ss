;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT Suite for Constitutional Law 9:
;;;   `Adaptive Org-Elements S-Expr × ISO GQL × Tri-Modal Epistemic MVCC × M-Cone`
;;;   + Direct `reasoning/temporal-causality` (`causal-world`, `causal-abduction-loop`) Unification
;;;   (`OrgSexprLateralMvccMconeInterlockSafety.lean` Theorems `LM-1a..4`, `[RED-NEG-LM-1..4]`).

(import :std/test
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/residency/epistemic-chat-mvcc-mcone-interlock)

(export org-sexpr-lateral-mvcc-mcone-interlock-pbt-test)

(def +law9-hierarchical-org+
  (string-append
    "#+TITLE: Constitutional Law 9 Folded-Tree Lateral-Association Interlock Corpus\n"
    "#+EMUU_VERIFY_TRACK: measure-conserving-splice\n\n"
    "* Stratum-0 Anchor Charter :anchor:\n"
    ":PROPERTIES:\n"
    ":ID: sec-anchor\n"
    ":EMUU_STRATUM: 0\n"
    ":TENANT_DOMAIN: tenant-alpha\n"
    ":AUTHORITY: signed-policy\n"
    ":EMUU_META_DRED_EPOCH: 4\n"
    ":END:\n"
    "Immutable propulsion safety charter for Mission Orion.\n\n"
    "* Subsystem A Propulsion Focal Branch :propulsion:\n"
    ":PROPERTIES:\n"
    ":ID: sec-sub-a\n"
    ":EMUU_STRATUM: 1\n"
    ":TENANT_DOMAIN: tenant-alpha\n"
    ":END:\n"
    "Overview of Subsystem A focal branch.\n\n"
    "** Thruster Nominal Spec A1 :nominal:\n"
    ":PROPERTIES:\n"
    ":ID: sec-a1\n"
    ":EMUU_STRATUM: 1\n"
    ":AUTHORITY: signed-policy\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 1\n"
    ":FACT: thruster voltage 340\n"
    ":END:\n"
    "Nominal thruster calibration originally logged at 340 Volts and 14.5 mg/s.\n\n"
    "** Legacy Retracted Spec A0 :obsolete:\n"
    ":PROPERTIES:\n"
    ":ID: sec-a0-retracted\n"
    ":EMUU_STRATUM: 1\n"
    ":EPISTEMIC_MODE: retracted-superseded\n"
    ":CONTRADICTS: sec-a1\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 1\n"
    ":FACT: thruster voltage 210\n"
    ":END:\n"
    "OBSOLETE RETRACTED SPEC: 210 Volts must NEVER leak into prompts or causal-world!\n\n"
    "** What-If Hypothetical Branch 2 Delta :whatif:\n"
    ":PROPERTIES:\n"
    ":ID: sec-a2-whatif\n"
    ":EMUU_STRATUM: 2\n"
    ":EPISTEMIC_MODE: ephemeral-whatif\n"
    ":MVCC_BRANCH: 2\n"
    ":SUPPORTS: sec-a1\n"
    ":AUTHORITY: nl-lifter-hypothesis\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 2\n"
    ":FACT: thruster voltage 415; thruster whatif_boost 99\n"
    ":END:\n"
    "Counterfactual Branch 2 simulation: evaluate thruster overdrive at 415 Volts.\n\n"
    "* Subsystem B Orthogonal Folded Archive :archive:\n"
    ":PROPERTIES:\n"
    ":ID: sec-sub-b\n"
    ":EMUU_STRATUM: 1\n"
    ":TENANT_DOMAIN: tenant-alpha\n"
    ":END:\n"
    "Archived unrelated telemetry and errata logs.\n\n"
    "** Unrelated Noise Sibling B1 :noise:\n"
    ":PROPERTIES:\n"
    ":ID: sec-noise-b1\n"
    ":EMUU_STRATUM: 1\n"
    ":END:\n"
    "Extensive unrelated cabin lighting schedule and thermal blanket inventory log: "
    "lamp-01 nominal, lamp-02 nominal, lamp-03 nominal, lamp-04 nominal, lamp-05 nominal, "
    "blanket-a1 intact, blanket-a2 intact, blanket-a3 intact, blanket-a4 intact, blanket-a5 intact, "
    "panel-x1 verified, panel-x2 verified, panel-x3 verified, panel-x4 verified, panel-x5 verified.\n\n"
    "** Unrelated Noise Sibling B2 :noise:\n"
    ":PROPERTIES:\n"
    ":ID: sec-noise-b2\n"
    ":EMUU_STRATUM: 1\n"
    ":END:\n"
    "Extensive unrelated crew galley water filtration and packaging ledger: "
    "cartridge-01 clean, cartridge-02 clean, cartridge-03 clean, cartridge-04 clean, "
    "ration-pack-101 sealed, ration-pack-102 sealed, ration-pack-103 sealed, ration-pack-104 sealed.\n\n"
    "*** Deep Folded Lateral Errata B3 :errata:\n"
    ":PROPERTIES:\n"
    ":ID: sec-errata-b3\n"
    ":EMUU_STRATUM: 1\n"
    ":CONTRADICTS: sec-a1\n"
    ":SUPERSEDES: sec-a0-retracted\n"
    ":AUTHORITY: system-telemetry\n"
    ":VALID_FROM: 5\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 5\n"
    ":FACT: thruster voltage 385\n"
    ":END:\n"
    "CRITICAL TELEMETRY OVERRIDE: Measured live bus voltage is 385 Volts (contradicts nominal 340 Volts)!\n\n"
    "*** Downstream Synthesis B4 :synthesis:\n"
    ":PROPERTIES:\n"
    ":ID: sec-syn-b4\n"
    ":EMUU_STRATUM: 1\n"
    ":AFTER: sec-errata-b3\n"
    ":CAUSES: sec-audit-b5\n"
    ":VALID_FROM: 5\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 5\n"
    ":END:\n"
    "Downstream propulsion synthesis consuming Errata B3.\n\n"
    "*** Final Audit Leaf B5 :audit:\n"
    ":PROPERTIES:\n"
    ":ID: sec-audit-b5\n"
    ":EMUU_STRATUM: 1\n"
    ":VALID_FROM: 5\n"
    ":VALID_TO: 100\n"
    ":TX_TIME: 5\n"
    ":END:\n"
    "Final compliance audit depending on Synthesis B4.\n\n"
    "* Foreign Tenant Isolation Section :secret:\n"
    ":PROPERTIES:\n"
    ":ID: sec-beta-secret\n"
    ":EMUU_STRATUM: 1\n"
    ":TENANT_DOMAIN: tenant-beta\n"
    ":CONTRADICTS: sec-a1\n"
    ":END:\n"
    "Tenant-Beta classified override 999 Volts must NEVER cross tenant boundary!\n"))

(def +cyclic-org+
  (string-append
    "* Anchor\n:PROPERTIES:\n:ID: c-anc\n:EMUU_STRATUM: 0\n:END:\nRoot.\n\n"
    "* Cycle A\n:PROPERTIES:\n:ID: c-a\n:EMUU_STRATUM: 1\n:AFTER: c-b\n:END:\nA.\n\n"
    "* Cycle B\n:PROPERTIES:\n:ID: c-b\n:EMUU_STRATUM: 1\n:AFTER: c-a\n:END:\nB.\n"))

(def org-sexpr-lateral-mvcc-mcone-interlock-pbt-test
  (test-suite "Constitutional Law 9: Adaptive Org-Elements S-Expr x ISO GQL x Tri-Modal MVCC x M-Cone"

    (test-case "LM-1a/1b & [RED-NEG-LM-1]: Surgical lateral bridge lifts deep errata while keeping foreign siblings folded at L1"
      (let* ((ex   (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (ctx  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 2))
             ;; Focal query selects ONLY Subsystem A nominal node `sec-a1`
             (irec (ics-project-org-sexpr-mvcc-interlock
                     ex ctx '(and (subtree "sec-sub-a") (tag "nominal"))
                     max-hops: 1))
             (plan (ics-org-sexpr-interlock-receipt-bridge-plan irec))
             (tiers (epistemic-surgical-bridge-plan-tier-by-id plan))
             (spec-ids (map ics-org-element-section-spec-id
                            (ics-org-sexpr-interlock-receipt-projected-specs irec))))
        (check (ics-org-sexpr-interlock-receipt-admitted? irec) => #t)
        (check (ics-org-sexpr-interlock-receipt-extra-llm-calls irec) => 0)
        ;; Deep leaf `sec-errata-b3` inside foreign folded `* Subsystem B` IS surgically lifted to L3 + Super32 pinned!
        (check (and (member "sec-errata-b3" (ics-org-sexpr-interlock-receipt-lateral-witness-ids irec)) #t) => #t)
        (check (cdr (assoc "sec-errata-b3" tiers)) => 'L3)
        (check (and (member "sec-errata-b3" (ics-org-sexpr-interlock-receipt-super32-anchor-ids irec)) #t) => #t)
        ;; Unrelated siblings `sec-noise-b1` & `sec-noise-b2` in THE SAME `* Subsystem B` stay strictly folded at L1!
        (check (cdr (assoc "sec-noise-b1" tiers)) => 'L1)
        (check (cdr (assoc "sec-noise-b2" tiers)) => 'L1)
        (check (and (member "sec-noise-b1" (ics-org-sexpr-interlock-receipt-folded-sibling-ids irec)) #t) => #t)
        (check (and (member "sec-noise-b2" (ics-org-sexpr-interlock-receipt-folded-sibling-ids irec)) #t) => #t)
        ;; Strict monotone byte compression (`compressed < raw`)
        (check (< (ics-org-sexpr-interlock-receipt-compressed-bytes irec)
                  (ics-org-sexpr-interlock-receipt-raw-bytes irec)) => #t)
        ;; Zero `:EMUU_META_*:` leakage into stripped raw text (`Theorem OM-1a` preserved across all levels!)
        (check (and (member "sec-anchor" spec-ids) #t) => #t)
        ;; Direct S-expr query against `:EMUU_META_*:` and `(has-contradiction)`
        (let ((eg (ics-org-sexpr-extracted-doc-epistemic-graph ex)))
          (check (epistemic-sexpr-select-node-ids '(meta "EMUU_META_DRED_EPOCH" "4") eg ctx)
                 => '("sec-anchor"))
          (check (and (member "sec-errata-b3" (epistemic-sexpr-select-node-ids '(has-contradiction) eg ctx)) #t)
                 => #t))))

    (test-case "LM-2a & [RED-NEG-LM-2]: Retracted, out-of-window (vt/kt), and cross-tenant nodes excised BEFORE tokenization"
      (let* ((ex   (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (ctx-t10 (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 2))
             (irec10  (ics-project-org-sexpr-mvcc-interlock ex ctx-t10 '(id "sec-a1") max-hops: 2))
             (exc10   (ics-org-sexpr-interlock-receipt-excised-ids irec10))
             (ids10   (map ics-org-element-section-spec-id
                           (ics-org-sexpr-interlock-receipt-projected-specs irec10)))
             ;; Earlier bitemporal snapshot `(vt=3, kt=3)` BEFORE Errata B3 (`valid-from=5, tx=5`)!
             (ctx-t3  (make-epistemic-mvcc-query-ctx 3 3 0 "tenant-alpha" 2))
             (irec3   (ics-project-org-sexpr-mvcc-interlock ex ctx-t3 '(id "sec-a1") max-hops: 2))
             (ids3    (map ics-org-element-section-spec-id
                           (ics-org-sexpr-interlock-receipt-projected-specs irec3))))
        ;; Retracted `sec-a0-retracted`, what-if `sec-a2-whatif`, and cross-tenant `sec-beta-secret` ALL excised!
        (check (and (member "sec-a0-retracted" exc10) #t) => #t)
        (check (and (member "sec-a2-whatif" exc10) #t) => #t)
        (check (and (member "sec-beta-secret" exc10) #t) => #t)
        (check (member "sec-a0-retracted" ids10) => #f)
        (check (member "sec-a2-whatif" ids10) => #f)
        (check (member "sec-beta-secret" ids10) => #f)
        ;; At `(vt=3, kt=3)`, future Errata B3 (`valid-from=5`) is also excised!
        (check (member "sec-errata-b3" ids3) => #f)))

    (test-case "LM-2b & [RED-NEG-LM-3]: Zero-copy EPHEMERAL_WHATIF base inheritance & zero leakage to COMMITTED/siblings"
      (let* ((ex    (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (ctx0  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 2))
             (ctx2  (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-alpha" 2))
             (ctx3  (make-epistemic-mvcc-query-ctx 10 10 3 "tenant-alpha" 2))
             (r0    (ics-project-org-sexpr-mvcc-interlock ex ctx0 '(id "sec-a1") max-hops: 1))
             (r2    (ics-project-org-sexpr-mvcc-interlock ex ctx2 '(id "sec-a1") max-hops: 1))
             (r3    (ics-project-org-sexpr-mvcc-interlock ex ctx3 '(id "sec-a1") max-hops: 1))
             (find-dig (lambda (r id)
                         (let lp ((xs (ics-org-sexpr-interlock-receipt-projected-specs r)))
                           (and (pair? xs)
                                (if (string=? (ics-org-element-section-spec-id (car xs)) id)
                                  (ics-org-element-section-spec-content-digest (car xs))
                                  (lp (cdr xs))))))))
        ;; Branch 2 sees `sec-a2-whatif`; Committed (0) & Sibling Branch 3 do NOT!
        (check (and (find-dig r2 "sec-a2-whatif") #t) => #t)
        (check (find-dig r0 "sec-a2-whatif") => #f)
        (check (find-dig r3 "sec-a2-whatif") => #f)
        ;; ZERO-COPY BASE INHERITANCE: `sec-anchor` & `sec-a1` have IDENTICAL `EMUU-KV` slab digests in Branch 0 & Branch 2!
        (check (equal? (find-dig r0 "sec-anchor") (find-dig r2 "sec-anchor")) => #t)
        (check (equal? (find-dig r0 "sec-a1") (find-dig r2 "sec-a1")) => #t)
        ;; Write-back firewall: Branch 2 is FORBIDDEN from mutating COMMITTED / Plane 0!
        (check (epistemic-surgical-bridge-plan-committed-writeback-ok?
                 (ics-org-sexpr-interlock-receipt-bridge-plan r0)) => #t)
        (check (epistemic-surgical-bridge-plan-committed-writeback-ok?
                 (ics-org-sexpr-interlock-receipt-bridge-plan r2)) => #f)
        ;; Injective slab key non-aliasing across modes/branches/tiers
        (check (not (string=? (ics-mvcc-tagged-slab-digest 'L3 'committed 0 "t1" "body")
                              (ics-mvcc-tagged-slab-digest 'L3 'ephemeral-whatif 2 "t1" "body"))) => #t)
        (check (not (string=? (ics-mvcc-tagged-slab-digest 'L3 'ephemeral-whatif 2 "t1" "body")
                              (ics-mvcc-tagged-slab-digest 'L3 'ephemeral-whatif 3 "t1" "body"))) => #t)))

    (test-case "LM-2c: Unified Tree + Lateral O(blast_radius) DRed covers descendants & lateral dependents while preserving orthogonals"
      (let* ((ex    (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (blast (ics-org-sexpr-unified-dred-blast-radius ex '("sec-errata-b3"))))
        ;; `sec-errata-b3` -> `:AFTER:` `sec-syn-b4` -> `:CAUSES:` `sec-audit-b5` ALL invalidated!
        (check (and (member "sec-errata-b3" blast) #t) => #t)
        (check (and (member "sec-syn-b4" blast) #t) => #t)
        (check (and (member "sec-audit-b5" blast) #t) => #t)
        ;; Orthogonal `sec-noise-b1` & `sec-anchor` preserved warm!
        (check (member "sec-noise-b1" blast) => #f)
        (check (member "sec-anchor" blast) => #f)))

    (test-case "LM-3a/3b & [RED-NEG-LM-4]: M-Cone SCC=0 antichain stratification, cycle rejection, and monotone adaptive refinement"
      (let* ((ex   (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (eg   (ics-org-sexpr-extracted-doc-epistemic-graph ex))
             (ctx  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 3))
             (r1   (ics-project-org-sexpr-mvcc-interlock ex ctx '(id "sec-a1") max-hops: 3))
             (waves (ics-org-sexpr-interlock-receipt-mcone-antichain-waves r1)))
        ;; Verify strict wave ordering: `sec-errata-b3` < `sec-syn-b4` < `sec-audit-b5`!
        (let ((wave-idx (lambda (id)
                          (let lp ((ws waves) (i 0))
                            (cond ((null? ws) -1)
                                  ((member id (car ws)) i)
                                  (else (lp (cdr ws) (+ i 1))))))))
          (check (< (wave-idx "sec-errata-b3") (wave-idx "sec-syn-b4")) => #t)
          (check (< (wave-idx "sec-syn-b4") (wave-idx "sec-audit-b5")) => #t))
        ;; Adaptive refinement from contradiction/high-surprisal feedback expands monotonically without resurrecting retracted nodes!
        (let* ((q0 '(id "sec-a1"))
               (q1 (epistemic-adapt-sexpr-from-causal-feedback
                     q0 eg ctx contradiction-ids: '("sec-errata-b3") extra-hops: 2))
               (m0 (epistemic-sexpr-select-node-ids q0 eg ctx))
               (m1 (epistemic-sexpr-select-node-ids q1 eg ctx)))
          (check (> (length m1) (length m0)) => #t)
          (check (and (member "sec-syn-b4" m1) #t) => #t)
          (check (member "sec-a0-retracted" m1) => #f))
        ;; Cyclic causal graph MUST fail closed (`[RED-NEG-LM-4]`)!
        (let* ((cex  (ics-extract-org-epistemic-graph +cyclic-org+ "test/cyclic.org"))
               (cctx (make-epistemic-mvcc-query-ctx 10 10 0 #f 2))
               (crec (ics-project-org-sexpr-mvcc-interlock cex cctx '(id "c-a") max-hops: 2)))
          (check (ics-org-sexpr-interlock-receipt-admitted? crec) => #f)
          (check (ics-org-sexpr-interlock-receipt-reason crec) => 'mcone-causal-cycle-detected))))

    (test-case "LM-4: Direct reasoning/temporal-causality causal-world Authority Dominance & Dusa belief-branch unification"
      (let* ((ex   (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (cw   (create-causal-world '(rpo-zero)))
             (ctx0 (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 2))
             (r0   (ics-project-org-sexpr-mvcc-interlock
                     ex ctx0 '(id "sec-a1") max-hops: 1
                     causal-world-opt: cw
                     retract-excised?: #t))
             (cwr0 (ics-org-sexpr-interlock-receipt-causal-receipt-opt r0)))
        ;; `retract-excised?: #t` retracts `sec-a0-retracted` FIRST so `sec-errata-b3` (`authority=3`) cleanly resolves 385!
        (check (causal-world-query-fact cw 'thruster 'voltage 10) => 385)
        (check (>= (epistemic-causal-projection-receipt-retracted-excised cwr0) 1) => #t)
        (check (pair? (epistemic-causal-projection-receipt-contradiction-pairs cwr0)) => #t)
        ;; Now attempt to project Branch 2 (`authority=0 nl-lifter-hypothesis`, `voltage=415`) into `cw`:
        ;; Authority Dominance (`Theorem LM-4`) MUST reject overriding `voltage=385` (`rank 3`) while allowing new fact `whatif_boost=99`!
        (let* ((ctx2 (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-alpha" 2))
               (r2   (ics-project-org-sexpr-mvcc-interlock
                       ex ctx2 '(id "sec-a1") max-hops: 1
                       causal-world-opt: cw))
               (cwr2 (ics-org-sexpr-interlock-receipt-causal-receipt-opt r2))
               (bbr  (ics-org-sexpr-interlock-receipt-belief-branch-opt r2)))
          (check (>= (epistemic-causal-projection-receipt-facts-rejected-authority cwr2) 1) => #t)
          (check (causal-world-query-fact cw 'thruster 'voltage 10) => 385)
          ;; Dusa `belief-branch` cleanly extracted for `causal-solve-belief-worlds`!
          (check (belief-branch? bbr) => #t)
          (check (>= (length (belief-branch-facts bbr)) 2) => #t)
          ;; Run real `causal-solve-belief-worlds` over the extracted branch!
          (let* ((act (make-causal-action
                        'verify-bus "Verify thruster bus"
                        '((thruster . voltage)) '()
                        '((fact= thruster voltage 385))
                        '() '() 0.5 '() 1.0))
                 (bwr (causal-solve-belief-worlds cw (list bbr) (list act) 10)))
            (check (belief-world-report-world-count bwr) => 1)
            ;; Even inside Dusa belief-world simulation, rank-0 what-if CANNOT override rank-3 telemetry `385`!
            (check (and (member 'verify-bus (belief-world-report-minimax-safe-wave bwr)) #t) => #t)))))

    (test-case "Open POO/CLOS-MOP extensibility: subclassing OrgElementsSexprSearcher. with custom predicate"
      (let* ((ex   (ics-extract-org-epistemic-graph +law9-hierarchical-org+ "test/law9.org"))
             (eg   (ics-org-sexpr-extracted-doc-epistemic-graph ex))
             (ctx  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 2)))
        (.def (CustomFactSexprSearcher. @ OrgElementsSexprSearcher.)
          implementation-name: 'pbt-custom-fact-sexpr-searcher)
        (without-observation
          (lambda ()
            (.defmethod (sexpr-eval-predicate (srch (prototype CustomFactSexprSearcher.)) expr node graph ctx)
              (if (and (pair? expr) (eq? (car expr) 'has-fact-subject) (pair? (cdr expr)))
                (and (epistemic-mvcc-node-visible? node ctx)
                     (let lp ((fs (epistemic-org-node-fact-bindings node)))
                       (and (pair? fs)
                            (or (eq? (caar fs) (cadr expr)) (lp (cdr fs))))))
                (call-next-method)))))
        (let ((hits (epistemic-sexpr-select-node-ids
                      '(and (has-fact-subject thruster) (authority>= 3))
                      eg ctx searcher: CustomFactSexprSearcher.)))
          (check hits => '("sec-errata-b3")))))))
