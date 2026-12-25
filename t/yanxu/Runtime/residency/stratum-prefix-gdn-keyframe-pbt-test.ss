;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Stratum-Partitioned Invariant `L1`-Spine
;;; Mounting, Bounded `<= 3`-Wave `L1`-Boundary GDN Keyframes, and Fail-Closed
;;; Partial `L1`-Spine Base Cache/PackStore Reuse (`GK-1..3`, `RED-NEG-GK-1..5`).

(import :std/test
        (only-in :std/string/misc string-contains)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
        :tao3k/kontinuum/std/lease/stratum-prefix-gdn-keyframe-closure
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-branch-intersects-blast?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
                 make-folded-cut-prefix-entry
                 sf-compute-lcp-len)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/runtime/residency/epistemic-hierarchical-kv-folder
        :tao3k/kontinuum/runtime/residency/epistemic-stratum-gdn-keyframe)

(export stratum-prefix-gdn-keyframe-pbt-test)

(def (%build-deep-cone-fixture (n-anc : :fixnum))
  (let* ((nodes '())
         (raw-ht (make-hash-table))
         (filler (apply string-append
                   (let lp ((k 0) (acc '()))
                     (if (fx>= k 24) acc
                       (lp (fx+ k 1)
                           (cons "Archival telemetry calibration audit line for longitudinal baseline verification.\n\n" acc)))))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n-anc))
      (let* ((sid (string-append "sec-anc-" (number->string i)))
             (pid (if (fx= i 0) #f (string-append "sec-anc-" (number->string (fx- i 1)))))
             (tok (cond ((fx= i 3) "ZETA-9941-CRYO")
                        ((fx= i 7) "ORION-7721-VALVE")
                        (else (string-append "SIG-" (number->string i)))))
             (txt (string-append
                    "* Ancestor " (number->string i) " Subsystem Protocol\n"
                    "Baseline nominal telemetry line for subsystem " (number->string i) ".\n\n"
                    ":CALIBRATION:\n"
                    ":TOKEN: " tok "\n"
                    ":END:\n\n"
                    filler)))
        (hash-put! raw-ht sid txt)
        (set! nodes (cons (make-epistemic-org-node
                            sid pid (or pid sid) (if pid 2 1) i
                            (string-append "Ancestor " (number->string i))
                            '() '() '() '() '() #f +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 100
                            "kontinuum/default" (string-length txt) (string-length txt) 64 '())
                          nodes))))
    (let* ((fsid "sec-focal")
           (ftxt (string-append
                   "* Focal Thermal Equilibrium Node\n"
                   "Steady-state core temperature is 418.7 K under closed-loop feedback.\n\n"
                   ":FOCAL_AUDIT:\n"
                   ":TOKEN: HELIX-4187-CORE\n"
                   ":END:\n\n"
                   filler)))
      (hash-put! raw-ht fsid ftxt)
      (set! nodes (cons (make-epistemic-org-node
                          fsid (string-append "sec-anc-" (number->string (fx- n-anc 1)))
                          (string-append "sec-anc-" (number->string (fx- n-anc 1))) 2 n-anc
                          "Focal Thermal Equilibrium Node"
                          '() '() '() '() '() #f +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 100
                          "kontinuum/default" (string-length ftxt) (string-length ftxt) 64 '())
                        nodes)))
    (let* ((rev-nodes (reverse nodes))
           (by-id (make-hash-table)))
      (for-each (lambda (nd) (hash-put! by-id (epistemic-org-node-id nd) nd)) rev-nodes)
      (let* ((graph (make-epistemic-org-graph rev-nodes '() by-id))
             (gidx  (epistemic-build-org-graph-index graph))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "kontinuum/default" 64))
             (cplan (epistemic-resolve-causal-cut
                      gidx ctx '(id "sec-focal") max-hops: 64
                      materialize-fn: (lambda (uid _nd) (cons uid (hash-ref raw-ht uid ""))))))
        (values cplan raw-ht)))))

(def (%sec-data->prefix-entries (sec-data : :list) (epoch : :fixnum) (l1-gdn-slot : :fixnum) (tip-gdn-slot : :fixnum))
  (let* ((l1-n (gk-prefix-l1-count sec-data))
         (n    (length sec-data)))
    (let lp ((xs sec-data) (i 0) (pos 0) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((v    (:- (car xs) :vector))
               (npos (fx+ pos 32))
               (gsl  (cond
                       ((fx= i (fx- n 1)) tip-gdn-slot)
                       ((and (fx> l1-n 0) (fx= i (fx- l1-n 1))) l1-gdn-slot)
                       ((fx= i 0) 0)
                       (else -1))))
          (lp (cdr xs) (fx+ i 1) npos
              (cons (make-folded-cut-prefix-entry
                      (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                      epoch npos gsl)
                    acc)))))))

(def stratum-prefix-gdn-keyframe-pbt-test
  (test-suite "GK-1..3 Stratum-Partitioned Invariant L1-Spine & Bounded <= 3-Wave GDN Keyframes"

    (test-case "GK-1: Invariant L1-spine prefix preserves 100% LCP across Anc3 -> Anc7 drill-downs"
      (let-values (((cplan raw-ht) (%build-deep-cone-fixture 12)))
        (let ((fht (make-hash-table)))
          (let-values (((sd-ov _p0 _s0 _a0 _l10 _l20 _l30 _r0)
                        (hf-project-causal-cut-sections
                          cplan fht raw-ht '(id "sec-focal")
                          "What is the steady-state core temperature and HELIX-4187-CORE?" #t 2048))
                       ((sd-a3 _p3 _s3 _a3 _l13 _l23 _l33 _r3)
                        (hf-project-causal-cut-sections
                          cplan fht raw-ht '(id "sec-focal")
                          "Drill down into Ancestor 3 ZETA-9941-CRYO verbatim token." #t 2048))
                       ((sd-a7 _p7 _s7 _a7 _l17 _l27 _l37 _r7)
                        (hf-project-causal-cut-sections
                          cplan fht raw-ht '(id "sec-focal")
                          "Drill down into Ancestor 7 ORION-7721-VALVE verbatim token." #t 2048)))
            ;; All 13 canonical sections sit in the invariant L1-spine prefix!
            (check (gk-prefix-l1-count sd-ov) => 13)
            (check (gk-prefix-l1-count sd-a3) => 13)
            (check (gk-prefix-l1-count sd-a7) => 13)
            ;; Detail overlay appended AFTER the 13 invariant L1 spines!
            (check (fx> (length sd-a3) 13) => #t)
            (check (fx> (length sd-a7) 13) => #t)
            (let* ((det-a3 (find (lambda (v) (string=? (vector-ref v 0) "sec-anc-3#detail")) sd-a3))
                   (det-a7 (find (lambda (v) (string=? (vector-ref v 0) "sec-anc-7#detail")) sd-a7)))
              (check (vector? det-a3) => #t)
              (check (vector? det-a7) => #t)
              (check (gk-overlay-section-id? (vector-ref det-a3 0)) => #t)
              (check (gk-overlay-section-id? (vector-ref det-a7 0)) => #t)
              (check (not (not (string-contains (vector-ref det-a3 5) "ZETA-9941-CRYO"))) => #t)
              (check (not (not (string-contains (vector-ref det-a7 5) "ORION-7721-VALVE"))) => #t))
            ;; Cross-ancestor LCP with live L1-boundary GDN keyframe hits ALL 13/13 L1 spines!
            (let* ((ent-ov (%sec-data->prefix-entries sd-ov 1 5 6))
                   (ent-a3 (%sec-data->prefix-entries sd-a3 1 5 7)))
              (check (sf-compute-lcp-len ent-ov sd-a3 1 require-gdn-slot?: #t) => 13)
              (check (sf-compute-lcp-len ent-a3 sd-a7 1 require-gdn-slot?: #t) => 13)
              (check (sf-compute-lcp-len ent-a3 sd-a7 1 require-gdn-slot?: #f) => 13))))))

    (test-case "GK-2: Bounded <= 3 prefill waves & <= 3 GDN slots across exhaustive grid"
      (for-each
        (lambda (has-gdn?)
          (do ((lcp 0 (fx+ lcp 1))) ((fx> lcp 16))
            (do ((rem-n 0 (fx+ rem-n 1))) ((fx> rem-n 20))
              (do ((l1-n 0 (fx+ l1-n 1))) ((fx> l1-n 16))
                (let ((p (gk-plan-gdn-keyframe-waves has-gdn? lcp rem-n l1-n)))
                  (check (fx<= (gk-gdn-keyframe-plan-waves p) 3) => #t)
                  (check (fx<= (gk-gdn-keyframe-plan-gdn-slots-alloc p) 3) => #t)
                  (when (and (fx> rem-n 0) (fx>= lcp 1) (fx>= lcp l1-n))
                    (check (gk-gdn-keyframe-plan-waves p) => 1)
                    (check (fx<= (gk-gdn-keyframe-plan-gdn-slots-alloc p) 1) => #t)))))))
        '(#f #t))
      ;; Cold mount of 13 L1 spines + 1 detail on Hybrid-GDN: exactly 3 waves + L1 keyframe!
      (let ((p (gk-plan-gdn-keyframe-waves #t 0 14 13)))
        (check (gk-gdn-keyframe-plan-waves p) => 3)
        (check (gk-gdn-keyframe-plan-l1-keyframed? p) => #t)
        (check (gk-gdn-keyframe-plan-capture-l1-base? p) => #t)
        (check (gk-gdn-keyframe-plan-gdn-slots-alloc p) => 3))
      ;; Pure-Attention: 1 single coalesced wave + still captures L1-base!
      (let ((pa (gk-plan-gdn-keyframe-waves #f 0 14 13)))
        (check (gk-gdn-keyframe-plan-waves pa) => 1)
        (check (gk-gdn-keyframe-plan-gdn-slots-alloc pa) => 0)
        (check (gk-gdn-keyframe-plan-capture-l1-base? pa) => #t)))

    (test-case "GK-3 & RED-NEG-GK-1..5: Fail-closed L1-base hydration, DRed coverage, and POO export"
      ;; Valid cold-process unseen drill-down L1-base hydration (ZeroUlp stored -> BoundedKl req)
      (check (gk-l1-base-hydration-admissible? 13 14 0 1 1 77 77 2 0) => #t)
      (check (gk-l1-base-hydration-admissible? 13 14 0 1 1 77 77 2 1) => #t)
      ;; Live LCP already covers full L1 spine -> skip redundant blit!
      (check (gk-l1-base-hydration-admissible? 13 14 13 1 1 77 77 2 1) => #f)
      ;; RED-NEG-GK-3: Cross-epoch & cross-tenant rejected fail-closed
      (check (gk-l1-base-hydration-admissible? 13 14 0 1 2 77 77 2 1) => #f)
      (check (gk-l1-base-hydration-admissible? 13 14 0 1 1 77 88 2 1) => #f)
      ;; RED-NEG-GK-4: Non-monotone cert upgrade rejected fail-closed
      (check (gk-l1-base-hydration-admissible? 13 14 0 1 1 77 77 0 1) => #f)
      (check (gk-l1-base-hydration-admissible? 13 14 0 1 1 77 77 0 2) => #f)
      ;; RED-NEG-GK-5: Overlay base ID extraction guarantees DRed covers L1-base + overlays
      (check (gk-base-section-id (gk-overlay-section-id "sec-anc-3")) => "sec-anc-3")
      (check (ef-branch-intersects-blast? '("sec-anc-0" "sec-anc-3" "sec-focal") '("sec-anc-3")) => #t)
      ;; Lossless detail delta extracts only non-L1 lines without thesis duplication
      (let* ((l1 "* Ancestor 3\nThesis line.\n")
             (l2 "* Ancestor 3\n:CALIBRATION:\n:TOKEN: ZETA-9941-CRYO\n:END:\nThesis line.\n")
             (dl (hf-extract-detail-delta l1 l2)))
        (check (not (not (string-contains dl "ZETA-9941-CRYO"))) => #t)
        (check (not (string-contains dl "Thesis line.")) => #t)
        (check (hf-extract-detail-delta l1 l1) => ""))
      ;; POO protocol exports intact
      (check (.@ StratumPrefixGdnKeyframePolicy. max-prefill-waves) => 3)
      (check (.@ EpistemicStratumGdnKeyframeCoordinator. feature-name)
             => 'stratum-prefix-l1-spine-and-bounded-gdn-keyframes))))
