;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3, [RED-NEG], ABBA & Modular Parity PBT Suite for:
;;;   Gate A: Byzantine Epoch Quorum Monotonic Historical Audit, Parent-Chain
;;;           Cohort Separation & Pending Pruning (`epoch-quorum-consensus.ss`)
;;;   Gate B: Parameter-Keyed Ascent Hop-Lattice Session Cache Soundness &
;;;           Live `.defmethod` Coherence (`temporal-scope-choice-engine.ss`)
;;;   Gate C: `Std.Protocols.DispatchGuard` Multi-Generic Lexicographic-LCB
;;;           Tiering 128-Expert Partition ABBA, Live `.defmethod :around`,
;;;           and Slot-Dependency Completeness (`lexicographic-lcb-tiering.ss`)
;;;   Gate D: `Std.Protocols.DispatchGuard` Temporal-Scope Expert Quota ABBA,
;;;           Live `.defmethod :around` & Slot-Dependency Completeness
;;;   Gate E: Live Apple Silicon Metal 3 Dispatch Sanity + Modular Parity Parity
;;;           (`latent-micro-propagator` + `lineage-registry` + `epoch-quorum-policy`)

(import :std/test
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/mop .defmethod prototype qualifier)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/protocols/dispatch-guard
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/epoch-quorum-consensus
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-choice-engine
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter)

(export epoch-quorum-session-cache-tiering-guard-pbt-test)

(def (%now-us)
  (fl* (host-clock-now-s) 1000000.0))

(def (%make-128-tiering-candidates)
  (let lp ((i 0) (acc '()))
    (if (fx>= i 128)
      (reverse acc)
      (lp (fx+ i 1)
          (cons (make-lexicographic-expert-candidate
                  i
                  (string-append "scope-" (number->string (fxmodulo i 4)))
                  (fx< i 4)
                  (fx= (fxmodulo i 29) 0)
                  (fx= (fxmodulo i 17) 0)
                  (and (fx>= i 4) (fx< i 12))
                  (fx= (fxmodulo i 2) 0)
                  (fx= (fxmodulo i 3) 0)
                  (fx= (fxmodulo i 5) 0)
                  3 1
                  (fx+ 4 (fxmodulo i 9))
                  (fx+ 1 (fxmodulo i 4))
                  (fx+ 4000 (fx* (fxmodulo i 10) 500))
                  (fx= (fxmodulo i 2) 0)
                  (if (fx= (fxmodulo i 2) 0) 0 1)
                  1000
                  (fxmodulo i 3))
                acc)))))

(def (%partition-signature p)
  (using (x p :- lexicographic-tier-partition)
    (list x.floor-cap x.s1-hard-cap x.s2-core-cap x.s3-scout-cap
          (map lexicographic-expert-candidate-expert-id x.s0-floor-spine)
          (map lexicographic-expert-candidate-expert-id x.s1-hard-causal)
          (map lexicographic-expert-candidate-expert-id x.s2a-consensus)
          (map lexicographic-expert-candidate-expert-id x.s2b-lead-core)
          (map lexicographic-expert-candidate-expert-id x.s2c-secondary)
          (map lexicographic-expert-candidate-expert-id x.s3-dusa-or-halo)
          (map lexicographic-expert-candidate-expert-id x.evict-cbf)
          (map lexicographic-expert-candidate-expert-id x.evict-dred-qsbr)
          (map lexicographic-expert-candidate-expert-id x.tier3-ssd))))

(def epoch-quorum-session-cache-tiering-guard-pbt-test
  (test-suite "Epoch Quorum Monotonicity, Ascent Session Cache, DispatchGuard Tiering & Modular Parity PBT"

    ;; ------------------------------------------------------------------
    ;; Gate A: Byzantine Epoch Quorum Monotonicity & Parent-Chain Safety
    ;; ------------------------------------------------------------------
    (test-case "Gate A: historical expected-prev-seal preserves monotonic head & splits conflicting parents"
      (let* ((coord   (make-epoch-quorum-coordinator #f #f #f #f))
             (verif   (make-epoch-quorum-coordinator #f #f #f #f))
             (tid     "tenant-monotonic-audit")
             (vals    '("did:v1" "did:v2" "did:v3")))
        (check (quorum-register-tenant-validators! coord tid vals) => 3)
        (check (quorum-register-tenant-validators! verif tid vals) => 3)
        ;; [RED-NEG] Conflicting parent-chain digests MUST NOT merge into one quorum!
        (let ((d-p1 (quorum-submit-attestation! coord tid 1 "did:v1" "cluster-alpha" "ckpt-1" "parent-A"))
              (d-p2 (quorum-submit-attestation! coord tid 1 "did:v2" "cluster-alpha" "ckpt-1" "parent-B")))
          (check (.@ d-p1 ok) => #t)
          (check (.@ d-p1 attestations_collected) => 1)
          (check (.@ d-p2 ok) => #t)
          (check (.@ d-p2 attestations_collected) => 1)
          (check (.@ d-p2 quorum_reached) => #f)
          (let ((s-split (quorum-finalize-epoch-seal! coord tid 1 "ckpt-1")))
            (check (.@ s-split ok) => #f)
            (check (.@ s-split reason) => "sub-quorum-threshold-not-met")))
        ;; Uniform parent chain reaches quorum (`did:v1` + `did:v3` on `parent-A`).
        (let ((d-p3 (quorum-submit-attestation! coord tid 1 "did:v3" "cluster-alpha" "ckpt-1" "parent-A")))
          (check (.@ d-p3 ok) => #t)
          (check (.@ d-p3 attestations_collected) => 2)
          (check (.@ d-p3 quorum_reached) => #t))
        (let* ((seal1 (quorum-finalize-epoch-seal! coord tid 1 "ckpt-1"))
               (v1    (quorum-verify-epoch-seal! verif seal1 tid)))
          (check (.@ seal1 ok) => #t)
          (check (.@ v1 ok) => #t)
          (check (quorum-tenant-last-epoch verif tid) => 1)
          ;; Finalize & verify Epoch 2
          (quorum-submit-attestation! coord tid 2 "did:v1" "cluster-alpha" "ckpt-2" "ckpt-1")
          (quorum-submit-attestation! coord tid 2 "did:v2" "cluster-alpha" "ckpt-2" "ckpt-1")
          (let* ((seal2    (quorum-finalize-epoch-seal! coord tid 2 "ckpt-2"))
                 (v2       (quorum-verify-epoch-seal! verif seal2 tid))
                 (head-ep2 (quorum-tenant-last-epoch verif tid))
                 (head-d2  (quorum-tenant-last-seal-digest verif tid)))
            (check (.@ seal2 ok) => #t)
            (check (.@ v2 ok) => #t)
            (check head-ep2 => 2)
            ;; [RED-NEG] Historical audit of Epoch 1 with explicit `expected-prev-seal:`
            ;; MUST verify ok while preserving monotonic `(head-ep2 = 2, head-d2)`!
            (let ((vhist (quorum-verify-epoch-seal! verif seal1 tid
                                                    expected-prev-seal: (.@ seal1 prev_seal_digest))))
              (check (.@ vhist ok) => #t)
              (check (.@ vhist seal_verified) => #t)
              (check (quorum-tenant-last-epoch verif tid) => head-ep2)
              (check (quorum-tenant-last-seal-digest verif tid) => head-d2))
            ;; [RED-NEG] Without `expected-prev-seal:`, replaying Epoch 1 is rejected!
            (let ((vrep (quorum-verify-epoch-seal! verif seal1 tid)))
              (check (.@ vrep ok) => #f)
              (check (.@ vrep reason) => "stale-seal-epoch-replay"))
            ;; [RED-NEG] Finalization rejects excessive epoch skew (> max_epoch_skew = 5).
            (let ((sskew (quorum-finalize-epoch-seal! coord tid 99 "ckpt-99")))
              (check (.@ sskew ok) => #f)
              (check (.@ sskew reason) => "epoch-skew-exceeds-policy"))
            (check (epoch-quorum-consensus-sealed?) => #t)
            (displayln "GATE-A-QUORUM-MONOTONICITY: OK")))))

    ;; ------------------------------------------------------------------
    ;; Gate B: Parameter-Keyed Ascent Hop-Lattice Session Cache Soundness
    ;; ------------------------------------------------------------------
    (test-case "Gate B: max-gql-hops parameter-keyed Ascent session cache never aliases"
      (let* ((edges '(("n0" . "n1") ("n1" . "n2") ("n2" . "n3") ("n3" . "n4")))
             ;; Query default engine (`max-gql-hops = 4`) FIRST.
             (ht4   (ascent-lattice-gql-hops '("n0") edges))
             ;; Derive strict 2-hop engine (`max-gql-hops = 2`) and query SECOND.
             (eng2  (derive-temporal-scope-choice-engine (.o max-gql-hops: 2)))
             (ht2   (ascent-lattice-gql-hops '("n0") edges engine: eng2)))
        (check (hash-ref ht4 "n0" -1) => 0)
        (check (hash-ref ht4 "n2" -1) => 2)
        (check (hash-ref ht4 "n4" -1) => 4)
        ;; [RED-NEG] Under the old singleton cache bug, `ht2` wrongly contained `n3=3` and `n4=4`!
        (check (hash-ref ht2 "n0" -1) => 0)
        (check (hash-ref ht2 "n1" -1) => 1)
        (check (hash-ref ht2 "n2" -1) => 2)
        (check (hash-ref ht2 "n3" #f) => #f)
        (check (hash-ref ht2 "n4" #f) => #f)
        ;; Re-querying default 4-hop engine still returns full 4-hop distances.
        (let ((ht4-again (choice-engine-gql-hops-guarded TemporalScopeChoiceEngine. '("n0") edges)))
          (check (hash-ref ht4-again "n4" -1) => 4))
        (displayln "GATE-B-ASCENT-SESSION-KEYED-CACHE: OK")))

    ;; ------------------------------------------------------------------
    ;; Gate C: Lexicographic-LCB Tiering DispatchGuard ABBA + Live Override
    ;; ------------------------------------------------------------------
    (test-case "Gate C: Lexicographic-LCB 128-expert partition ABBA, parity & live .defmethod"
      (let* ((cands  (%make-128-tiering-candidates))
             (p-grd  (tiering-policy-partition-candidates-guarded
                       LexicographicLcbTieringPolicy. cands 32 4 'lineage-led 0))
             (p-raw  (tiering-policy-partition-candidates
                       LexicographicLcbTieringPolicy. cands 32 4 'lineage-led 0)))
        ;; Exact structural parity between guarded and generic entry points.
        (check (%partition-signature p-grd) => (%partition-signature p-raw))
        ;; Slot-dependency completeness check (zero dead mixin shells!).
        (let ((deps (lexicographic-lcb-tiering-slot-dependencies)))
          (check (pair? deps) => #t)
          (check (fx>= (length deps) 10) => #t))
        ;; ABBA: single-call guarded vs per-candidate uncached CLOS generic dispatch.
        (let* ((n-grd 50)
               (n-raw 4)
               (t0 (%now-us))
               (_g1 (do ((i 0 (fx+ i 1))) ((fx>= i n-grd))
                      (tiering-policy-partition-candidates-guarded
                        LexicographicLcbTieringPolicy. cands 32 4 'lineage-led 0)))
               (us-g1 (fl/ (fl- (%now-us) t0) (exact->inexact n-grd)))
               (t1 (%now-us))
               (_r1 (do ((i 0 (fx+ i 1))) ((fx>= i n-raw))
                      (for-each
                        (lambda (c) (tiering-policy-assign-stratum LexicographicLcbTieringPolicy. c 'lineage-led 0 0 8))
                        (take cands 16))))
               (us-r1 (fl* (fl/ (fl- (%now-us) t1) (exact->inexact n-raw)) 8.0))
               (t2 (%now-us))
               (_r2 (do ((i 0 (fx+ i 1))) ((fx>= i n-raw))
                      (for-each
                        (lambda (c) (tiering-policy-assign-stratum LexicographicLcbTieringPolicy. c 'lineage-led 0 0 8))
                        (take cands 16))))
               (us-r2 (fl* (fl/ (fl- (%now-us) t2) (exact->inexact n-raw)) 8.0))
               (t3 (%now-us))
               (_g2 (do ((i 0 (fx+ i 1))) ((fx>= i n-grd))
                      (tiering-policy-partition-candidates-guarded
                        LexicographicLcbTieringPolicy. cands 32 4 'lineage-led 0)))
               (us-g2 (fl/ (fl- (%now-us) t3) (exact->inexact n-grd)))
               (mean-g (fl* 0.5 (fl+ us-g1 us-g2)))
               (mean-r (fl* 0.5 (fl+ us-r1 us-r2)))
               (speedup (fl/ mean-r (flmax 0.01 mean-g))))
          (displayln "GATE-C-TIERING-128-ABBA: guarded=" mean-g "us raw=" mean-r "us speedup=" speedup "x")
          (check (fl>= speedup 20.0) => #t))
        ;; Live `.defmethod :around` on an INNER generic (`tiering-policy-empirical-bayes-lcb-bp`)
        ;; MUST immediately invalidate the conjunctive guard and propagate through `partition-candidates-guarded`!
        (let* ((sample (car (filter (lambda (c)
                                      (and (not (lexicographic-expert-candidate-is-floor? c))
                                           (not (lexicographic-expert-candidate-defeated? c))))
                                    cands)))
               (base-lcb (tiering-policy-empirical-bayes-lcb-bp-guarded
                           LexicographicLcbTieringPolicy. sample))
               (override-calls 0))
          (.defmethod (tiering-policy-empirical-bayes-lcb-bp
                        (policy (prototype LexicographicLcbTieringPolicy.))
                        cand)
            (qualifier around)
            (set! override-calls (fx+ override-calls 1))
            (fxmin +met-bp-one+ (fx+ (call-next-method) 1)))
          (let ((new-lcb (tiering-policy-empirical-bayes-lcb-bp-guarded
                           LexicographicLcbTieringPolicy. sample)))
            (check (fx> override-calls 0) => #t)
            (check new-lcb => (fxmin +met-bp-one+ (fx+ base-lcb 1))))
          (let ((before-part override-calls))
            (tiering-policy-partition-candidates-guarded
              LexicographicLcbTieringPolicy. (take cands 4) 32 4 'lineage-led 0)
            (check (fx> override-calls before-part) => #t))
          (displayln "GATE-C-LIVE-INNER-DEFMETHOD-COHERENCE: OK"))))

    ;; ------------------------------------------------------------------
    ;; Gate D: Temporal-Scope Expert Quota DispatchGuard ABBA + Live Override
    ;; ------------------------------------------------------------------
    (test-case "Gate D: Temporal-Scope Expert Quota ABBA, slot-deps & live .defmethod"
      (let* ((desc (make-temporal-scope-descriptor
                     "scope-alpha" 'org-section 42 7 0 2 1 1 0 100 500 #f #f #f 6 '() '("s1")))
             (ev-g (scope-policy-evaluate-guarded PercentageQuotaEnvelopePolicy. desc 42 7 0 200 50))
             (ev-r (scope-policy-evaluate PercentageQuotaEnvelopePolicy. desc 42 7 0 200 50)))
        (check (temporal-scope-eval-result-lifecycle ev-g) => (temporal-scope-eval-result-lifecycle ev-r))
        (check (temporal-scope-eval-result-effective-weight ev-g) => (temporal-scope-eval-result-effective-weight ev-r))
        (let ((deps (temporal-scope-policy-slot-dependencies)))
          (check (pair? deps) => #t)
          (check (fx>= (length deps) 10) => #t))
        ;; ABBA on per-slot `scope-policy-admit-live-decode-victim?`
        (let* ((n-grd 4000)
               (n-raw 40)
               (t0 (%now-us))
               (_g1 (do ((i 0 (fx+ i 1))) ((fx>= i n-grd))
                      (scope-policy-admit-live-decode-victim?-guarded
                        PercentageQuotaEnvelopePolicy. 12 8 32 #f #f #t 100 200 4 5 3 6)))
               (us-g1 (fl/ (fl- (%now-us) t0) (exact->inexact n-grd)))
               (t1 (%now-us))
               (_r1 (do ((i 0 (fx+ i 1))) ((fx>= i n-raw))
                      (scope-policy-admit-live-decode-victim?
                        PercentageQuotaEnvelopePolicy. 12 8 32 #f #f #t 100 200 4 5 3 6)))
               (us-r1 (fl/ (fl- (%now-us) t1) (exact->inexact n-raw)))
               (t2 (%now-us))
               (_r2 (do ((i 0 (fx+ i 1))) ((fx>= i n-raw))
                      (scope-policy-admit-live-decode-victim?
                        PercentageQuotaEnvelopePolicy. 12 8 32 #f #f #t 100 200 4 5 3 6)))
               (us-r2 (fl/ (fl- (%now-us) t2) (exact->inexact n-raw)))
               (t3 (%now-us))
               (_g2 (do ((i 0 (fx+ i 1))) ((fx>= i n-grd))
                      (scope-policy-admit-live-decode-victim?-guarded
                        PercentageQuotaEnvelopePolicy. 12 8 32 #f #f #t 100 200 4 5 3 6)))
               (us-g2 (fl/ (fl- (%now-us) t3) (exact->inexact n-grd)))
               (mean-g (fl* 0.5 (fl+ us-g1 us-g2)))
               (mean-r (fl* 0.5 (fl+ us-r1 us-r2)))
               (speedup (fl/ mean-r (flmax 0.001 mean-g))))
          (displayln "GATE-D-QUOTA-VICTIM-ABBA: guarded=" mean-g "us raw=" mean-r "us speedup=" speedup "x")
          (check (fl>= speedup 50.0) => #t))
        ;; Live `.defmethod :around` override on `scope-policy-priority-weight`
        (let ((base-w (scope-policy-priority-weight-guarded PercentageQuotaEnvelopePolicy. desc))
              (around-hits 0))
          (.defmethod (scope-policy-priority-weight
                        (policy (prototype PercentageQuotaEnvelopePolicy.))
                        d)
            (qualifier around)
            (set! around-hits (fx+ around-hits 1))
            (fx+ (call-next-method) 7))
          (let ((new-w (scope-policy-priority-weight-guarded PercentageQuotaEnvelopePolicy. desc)))
            (check (fx> around-hits 0) => #t)
            (check new-w => (fx+ base-w 7)))
          (displayln "GATE-D-LIVE-QUOTA-DEFMETHOD-COHERENCE: OK"))))

    ;; ------------------------------------------------------------------
    ;; Gate E: Live Apple Silicon Metal 3 Sanity + Modular Parity Split Parity
    ;; ------------------------------------------------------------------
    (test-case "Gate E: live Metal 3 sanity & Modular Parity split parity (latent-micro-propagator + lineage-registry)"
      ;; 1. Live Metal 3 device blit roundtrip sanity
      (dock-blind-gpu-device-capability!)
      (let* ((prog (gpu-prog-create #f 64))
             (b0   (gpu-prog-alloc-raw-buf! prog 1024 0))
             (b1   (gpu-prog-alloc-raw-buf! prog 1024 0))
             (tape (make-u8vector +dev-disp-bytes+ 0))
             (src  (make-u32vector 16 42))
             (dst  (make-u32vector 16 0)))
        (unwind-protect
          (begin
            (check (fx>= b0 0) => #t)
            (check (fx>= b1 0) => #t)
            (gpu-prog-write-u32! prog b0 0 src 16)
            (pack-gpu-blit-copy-256b! tape 0 b0 b1 64 0 0)
            (let ((tk (gpu-prog-submit-tape! prog tape 1)))
              (check (fx>= tk 0) => #t)
              (check (gpu-prog-wait-ticket! prog tk) => 0)
              (gpu-prog-release-tickets! prog))
            (gpu-prog-read-u32! prog b1 0 dst 16)
            (check (u32vector-ref dst 0) => 42)
            (check (u32vector-ref dst 15) => 42))
          (gpu-prog-close! prog)))
      ;; 2. Vyzo split parity: `latent-micro-propagator` + `latent-micro-propagator-sketch`
      (let* ((st   (make-latent-propagator-core 32 128 #f))
             (h    (make-f32vector 128 0.25))
             (out  (make-f64vector 32 0.0)))
        (check (latent-micro-propagator-sealed?) => #t)
        (check (latent-propagator-dims-valid? 32 128) => #t)
        (check (latent-sketch-bounds-valid? 128 0 128 32 32) => #t)
        (latent-sketch-hidden-into! h 128 out 32)
        (latent-propagator-observe-verified! st 11 h 128)
        (latent-propagator-observe-verified! st 22 h 128)
        (latent-propagator-observe-verified! st 33 h 128)
        (let* ((hdl (latent-propagator-launch-overlap! st 4 0.0 0))
               (res (latent-propagator-join-overlap! st hdl)))
          (check (list? res) => #t))
        (latent-propagator-close-overlap! st))
      ;; 3. Vyzo split parity: `lineage-registry` + `lineage-registry-contracts`
      (let* ((reg (make-lineage-registry
                    "vyzo-parity-reg"
                    TelemetryGuardSpec
                    (list (cons "guard-main" EvolvableTelemetryGuard.))))
             (st0 (lineage-registry-telemetry-status reg "guard-main")))
        (check (lineage-registry-active-generation reg "guard-main") => 0)
        (check (.@ st0 observations_count) => 0)
        (let ((rb (lineage-registry-rollback! reg "guard-main" 99)))
          (check (.@ rb rollback_ok) => #f)))
      (displayln "GATE-E-METAL3-AND-VYZO-PARITY: OK")
      (displayln "HARNESS-OK"))))
