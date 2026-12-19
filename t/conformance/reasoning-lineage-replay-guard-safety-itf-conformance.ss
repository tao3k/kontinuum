;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/lineage-replay-guard.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        :std/string/utf8
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :tao3k/kontinuum/profiles/inference/json-proto-codec proto->json-hash)
        (only-in :tao3k/kontinuum/reasoning/evolution/disagg-cluster disagg-u8vector-digest)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/lineage-replay-guard)

(include "conformance-funflow-runner.ss")

;; Hoisted shared guard instance for concurrent p8 tenant registration & policy reads.
(def %p8-shared-guard
  (make-lineage-replay-guard #f #f #f #f local-subcluster: "cluster-p8"))

(.def (ReasoningLineageReplayGuardSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-lineage-replay-guard-safety"
  source-path:          "reasoning/evolution/lineage-replay-guard.ss"
  boundary-probe-id:    "reasoning-lineage-replay-guard-safety:bounds"
  concurrency-probe-id: "reasoning-lineage-replay-guard-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state & policy invariants (all 10 sealed slots + positive bounds)
    (cf-assert-true!  "sealed"    (lineage-replay-guard-sealed?))
    (cf-assert-true!  "base-ok"   (lineage-guard-policy-invariants-valid? LineageReplayGuardPolicy.))
    (cf-assert-true!  "evol-ok"   (lineage-guard-policy-invariants-valid? EvolvableLineageReplayGuardPolicy.))
    (cf-assert-false! "no-mtls"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. require_mtls_replay_sync: #f)))
    (cf-assert-false! "no-ucan"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. require_ucan_checkpoint_custody: #f)))
    (cf-assert-false! "no-chain"  (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. require_hash_chain_continuity: #f)))
    (cf-assert-false! "no-rw"     (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. forbid_history_rewrite: #f)))
    (cf-assert-false! "no-q"      (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. forbid_quarantined_checkpoint_source: #f)))
    (cf-assert-false! "no-df"     (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. forbid_defederated_checkpoint_export: #f)))
    (cf-assert-false! "no-xt"     (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. forbid_cross_tenant_replay_bleed: #f)))
    (cf-assert-false! "bad-par"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. require_parity_pct: 99)))
    (cf-assert-false! "bad-dr"    (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. max_drift_ppm: 1)))
    (cf-assert-false! "bad-mb0"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. max_phys_mb: 0)))
    (cf-assert-false! "bad-mbhi"  (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. max_phys_mb: 513)))
    (cf-assert-false! "bad-mgn"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. hysteresis_min_margin_milli: 0)))
    (cf-assert-false! "bad-cool"  (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. cooldown_promotion_epochs: 0)))
    (cf-assert-false! "bad-rev"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. max_consecutive_reversals: 0)))
    (cf-assert-false! "bad-win"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. slow_drift_window_epochs: 0)))
    (cf-assert-false! "bad-ret"   (lineage-guard-policy-invariants-valid? (.cc LineageReplayGuardPolicy. checkpoint_retain_generations: 0)))

    ;; 2. Hysteresis & cooldown admission boundaries
    (cf-assert-true!  "hys-ok"    (lineage-guard-hysteresis-admit? 25 25 3 1 2))
    (cf-assert-false! "hys-sub"   (lineage-guard-hysteresis-admit? 24 25 3 1 2))
    (cf-assert-false! "hys-cool"  (lineage-guard-hysteresis-admit? 50 25 2 1 2))
    (cf-assert-false! "hys-rw"    (lineage-guard-hysteresis-admit? 50 25 0 1 1))
    (cf-assert-false! "hys-m0"    (lineage-guard-hysteresis-admit? 50 0 3 1 1))
    (cf-assert-false! "hys-c0"    (lineage-guard-hysteresis-admit? 50 25 3 1 0))

    ;; 3. Guard constructor, set-policy!, register-tenant! & accessors
    (let ((g (make-lineage-replay-guard #f #f #f #f local-subcluster: "cluster-alpha")))
      (cf-assert-true! "g-pred"   (lineage-replay-guard? g))
      (cf-assert-true! "g-pol"    (lineage-guard-policy-invariants-valid? (lineage-guard-policy g)))
      (cf-assert-eq!   "g-ent0"   (lineage-guard-entry-count g) 0)
      (cf-assert-eq!   "g-adm0"   (lineage-guard-admissions g) 0)
      (cf-assert-eq!   "g-hys0"   (lineage-guard-hysteresis-drops g) 0)
      (cf-assert-eq!   "g-cl0"    (lineage-guard-cooldown-drops g) 0)
      (cf-assert-eq!   "g-fl0"    (lineage-guard-flapping-drops g) 0)
      (cf-assert-eq!   "g-sd0"    (lineage-guard-slow-drift-contained g) 0)
      (cf-assert-eq!   "g-xt0"    (lineage-guard-cross-tenant-drops g) 0)
      (cf-assert-eq!   "g-qr0"    (lineage-guard-quarantine-drops g) 0)
      (cf-assert-eq!   "g-df0"    (lineage-guard-defederated-drops g) 0)
      (cf-assert-eq!   "g-tm0"    (lineage-guard-tamper-drops g) 0)
      (cf-assert-eq!   "g-rp0"    (lineage-guard-replays-verified g) 0)
      (cf-assert-true! "g-tip"    (string? (lineage-guard-chain-tip g)))
      (cf-assert-true! "g-ttip"   (string=? (lineage-guard-tenant-chain-tip g "t1") (lineage-guard-chain-tip g)))
      (cf-assert-true! "g-reg"    (lineage-guard-register-tenant! g "t1" '("did:a" "did:b")))
      (cf-assert-true! "g-reg-e"  (cf-rejects-error? (lambda () (lineage-guard-register-tenant! g "" '("did:a")))))
      (cf-assert-true! "g-reg-nl" (cf-rejects-error? (lambda () (lineage-guard-register-tenant! g "t1" "not-a-list"))))
      (cf-assert-true! "g-sp-bad" (cf-rejects-error?
                                    (lambda () (lineage-guard-set-policy! g (.cc LineageReplayGuardPolicy. forbid_history_rewrite: #f)))))
      (cf-assert-true! "g-mk-bad" (cf-rejects-error?
                                    (lambda () (make-lineage-replay-guard #f #f #f #f
                                                 policy: (.cc LineageReplayGuardPolicy. require_mtls_replay_sync: #f))))))

    ;; 4. Evolution runner exercises both flap-n >= 1 and flap-n = 0 branches cleanly
    (let-values (((s1 c1 _h1)
                  (evolution-evolve-lineage-replay-guard-policy!
                    snapshot-path: "/tmp/kont_w63_lrg_f1.json"
                    flapping-blocked: 1 slow-drift-contained: 1 replays-verified: 1 tampers-blocked: 1))
                 ((s0 c0 _h0)
                  (evolution-evolve-lineage-replay-guard-policy!
                    snapshot-path: "/tmp/kont_w63_lrg_f0.json"
                    flapping-blocked: 0 slow-drift-contained: 0 replays-verified: 0 tampers-blocked: 0)))
      (cf-assert-true! "ev-c1-ok"  (lineage-guard-policy-invariants-valid? c1))
      (cf-assert-true! "ev-c0-ok"  (lineage-guard-policy-invariants-valid? c0))
      (cf-assert-eq!   "ev-c1-cl"  (.@ c1 cooldown_promotion_epochs) 2)
      (cf-assert-true! "ev-c0-cl"  (fx>= (.@ c0 cooldown_promotion_epochs) 1))
      (cf-assert-true! "ev-s1-pos" (fx> (.@ s1 champion_speedup_milli) 1100))
      (cf-assert-true! "ev-s0-pos" (fx> (.@ s0 champion_speedup_milli) 1100))
      (cf-assert-true! "ev-diff"   (not (fx= (.@ s1 champion_speedup_milli) (.@ s0 champion_speedup_milli)))))

    ;; 5. Deterministic replay audit: valid monotonic chain verified, non-monotonic rewrite rejected
    (let* ((g        (make-lineage-replay-guard #f #f #f #f local-subcluster: "cluster-alpha"))
           (genesis  (lineage-guard-chain-tip g))
           (edig1    (disagg-u8vector-digest
                       (string->utf8 (string-append "entry|1|1|t1|dom|cand-a|did:a|1600|1600|" genesis))))
           (cdig     (disagg-u8vector-digest
                       (string->utf8 (string-append "checkpoint|ckpt-1|did:g|t1|1|" genesis "|" edig1 "|1"))))
           (snap     (.o schema_version: 1 checkpoint_id: "ckpt-1" guard_did: "did:g"
                         tenant_id: "t1" epoch: 1 entry_count: 1
                         prev_checkpoint_digest: genesis chain_digest: cdig
                         entries: (list (.o seq: 1 epoch: 1 tenant_id: "t1" domain_id: "dom"
                                            candidate_name: "cand-a" proposer_did: "did:a"
                                            speedup_milli: 1600 delta_speedup_milli: 1600
                                            prev_digest: genesis entry_digest: edig1))))
           (spath    "/tmp/kont_w63_lrg_valid_snap.json"))
      (call-with-output-file spath
        (lambda (p) (write-json p (proto->json-hash LineageCheckpointSnapshot snap))))
      (let ((rep (lineage-guard-replay-audit! g spath expected-tenant-id: "t1" expected-prev-digest: genesis)))
        (cf-assert-true!  "rep-ok"  (.@ rep ok))
        (cf-assert-true!  "rep-ver" (.@ rep chain_verified))
        (cf-assert-false! "rep-nt"  (.@ rep tamper_detected))
        (cf-assert-eq!    "rep-cnt" (.@ rep replayed_entries) 1)
        (cf-assert-eq!    "rep-ep"  (.@ rep restored_epoch) 1))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((tid (string-append "tenant-w" (number->string wid))))
      (cf-assert-true!  "p8-sealed" (lineage-replay-guard-sealed?))
      (cf-assert-true!  "p8-pol"    (lineage-guard-policy-invariants-valid? (lineage-guard-policy %p8-shared-guard)))
      (cf-assert-true!  "p8-reg"    (lineage-guard-register-tenant! %p8-shared-guard tid (list "did:w")))
      (cf-assert-true!  "p8-hys"    (lineage-guard-hysteresis-admit? (fx+ 25 iter) 25 (fx+ 3 iter) 1 2))
      (cf-assert-false! "p8-sub"    (lineage-guard-hysteresis-admit? 10 25 (fx+ 3 iter) 1 2))))

  check-state!:
  (lambda (st tag)
    (let ((invs  (cf-state-int  st "sealedInvariantCount"))
          (bad?  (cf-state-bool st "submarginOrRewriteAdmitted"))
          (seal? (cf-state-bool st "lineageReplayGuardSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":invs") invs 10)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (lineage-replay-guard-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningLineageReplayGuardSafetySpec. args))
