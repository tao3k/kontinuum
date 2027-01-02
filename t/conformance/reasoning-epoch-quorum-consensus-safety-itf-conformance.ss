;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/epoch-quorum-consensus.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/epoch-quorum-consensus)

(include "conformance-funflow-runner.ss")

(.def (ReasoningEpochQuorumConsensusSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-epoch-quorum-consensus-safety"
  source-path:          "reasoning/evolution/epoch-quorum-consensus.ss"
  boundary-probe-id:    "reasoning-epoch-quorum-consensus-safety:bounds"
  concurrency-probe-id: "reasoning-epoch-quorum-consensus-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, policy invariants & quorum threshold boundaries
    (cf-assert-true!  "sealed"   (epoch-quorum-consensus-sealed?))
    (cf-assert-true!  "pol-base" (quorum-policy-invariants-valid? EpochQuorumConsensusPolicy.))
    (cf-assert-true!  "pol-evol" (quorum-policy-invariants-valid? EvolvableEpochQuorumConsensusPolicy.))
    (cf-assert-false! "pol-bad1" (quorum-policy-invariants-valid?
                                   (.mix (.o forbid_sub_quorum_finalization: #f) EpochQuorumConsensusPolicy.)))
    (cf-assert-false! "pol-bad2" (quorum-policy-invariants-valid?
                                   (.mix (.o quorum_threshold_pct: 40) EpochQuorumConsensusPolicy.)))
    (cf-assert-false! "pol-bad3" (quorum-policy-invariants-valid?
                                   (.mix (.o max_phys_mb: 1024) EpochQuorumConsensusPolicy.)))
    (cf-assert-true!  "qth-3of4" (quorum-threshold-satisfied? 3 4 2 60))
    (cf-assert-false! "qth-2of4" (quorum-threshold-satisfied? 2 4 2 60))
    (cf-assert-false! "qth-min3" (quorum-threshold-satisfied? 2 3 3 60))
    (cf-assert-false! "qth-e0"   (quorum-threshold-satisfied? 0 0 2 60))

    ;; 2. Fail-closed policy enforcement in coordinator constructor & setter
    (let ((bad-pol (.mix (.o require_parity_pct: 90) EpochQuorumConsensusPolicy.)))
      (cf-assert-true! "mk-bad-pol"
        (cf-rejects-error? (lambda () (make-epoch-quorum-coordinator #f #f #f #f policy: bad-pol))))
      (let ((c (make-epoch-quorum-coordinator #f #f #f #f)))
        (cf-assert-true! "c-is" (epoch-quorum-coordinator? c))
        (cf-assert-true! "set-bad-pol"
          (cf-rejects-error? (lambda () (quorum-coordinator-set-policy! c bad-pol))))
        (quorum-coordinator-set-policy! c EpochQuorumConsensusPolicy.)
        (cf-assert-true! "pol-get" (quorum-policy-invariants-valid? (quorum-coordinator-policy c)))))

    ;; 3. Hermetic multi-validator attestation, skew, duplicate, equivocation containment & seal verification
    (let ((cp (make-epoch-quorum-coordinator #f #f #f #f local-subcluster: "cluster-alpha"))
          (cb (make-epoch-quorum-coordinator #f #f #f #f local-subcluster: "cluster-alpha"))
          (dig1 "ckpt-digest-e1-aaaa")
          (pdig1 "ckpt-genesis-0000")
          (dig2 "ckpt-digest-e2-bbbb"))
      ;; Empty tenant rejected fail-closed; dedup preserves 4 distinct validators
      (cf-assert-eq! "reg-empty" (quorum-register-tenant-validators! cp "" '("did:a")) 0)
      (cf-assert-eq! "reg-p" (quorum-register-tenant-validators! cp "tenant-a" '("did:p" "did:a" "did:b" "did:m" "did:a" "")) 4)
      (cf-assert-eq! "reg-b" (quorum-register-tenant-validators! cb "tenant-a" '("did:p" "did:a" "did:b" "did:m")) 4)
      (cf-assert-eq! "last-ep0" (quorum-tenant-last-epoch cp "tenant-a") 0)

      ;; Gate 1 (invalid args), Gate 3 (cross-tenant), Gate 5 (excessive skew)
      (let ((d-inv  (quorum-submit-attestation! cp "" 1 "did:p" "cluster-alpha" dig1 pdig1))
            (d-xt   (quorum-submit-attestation! cp "tenant-a" 1 "did:rogue" "cluster-alpha" dig1 pdig1))
            (d-skew (quorum-submit-attestation! cp "tenant-a" 99 "did:p" "cluster-alpha" dig1 pdig1)))
        (cf-assert-false! "inv-ok"  (.@ d-inv ok))
        (cf-assert-false! "xt-ok"   (.@ d-xt ok))
        (cf-assert-false! "skew-ok" (.@ d-skew ok)))

      ;; 2-of-4 (50% < 60%) accepted awaiting quorum; duplicate ignored; sub-quorum finalization blocked
      (let ((dp (quorum-submit-attestation! cp "tenant-a" 1 "did:p" "cluster-alpha" dig1 pdig1))
            (da (quorum-submit-attestation! cp "tenant-a" 1 "did:a" "cluster-alpha" dig1 pdig1))
            (dd (quorum-submit-attestation! cp "tenant-a" 1 "did:a" "cluster-alpha" dig1 pdig1))
            (sq (quorum-finalize-epoch-seal! cp "tenant-a" 1 dig1)))
        (cf-assert-true!  "dp-ok"   (.@ dp ok))
        (cf-assert-true!  "da-ok"   (.@ da ok))
        (cf-assert-false! "da-q"    (.@ da quorum_reached))
        (cf-assert-false! "dd-ok"   (.@ dd ok))
        (cf-assert-false! "sq-ok"   (.@ sq ok)))

      ;; Byzantine equivocation (did:m double-votes conflicting digest) -> contained & purged!
      (let ((dm1 (quorum-submit-attestation! cp "tenant-a" 1 "did:m" "cluster-alpha" dig1 pdig1))
            (dme (quorum-submit-attestation! cp "tenant-a" 1 "did:m" "cluster-alpha" "forged-split" pdig1))
            (dmq (quorum-submit-attestation! cp "tenant-a" 1 "did:m" "cluster-alpha" dig1 pdig1))
            (sq2 (quorum-finalize-epoch-seal! cp "tenant-a" 1 dig1)))
        (cf-assert-true!  "dm1-ok"  (.@ dm1 ok))
        (cf-assert-false! "dme-ok"  (.@ dme ok))
        (cf-assert-true!  "dme-eq"  (.@ dme equivocation_detected))
        (cf-assert-true!  "dme-byz" (.@ dme byzantine_contained))
        (cf-assert-false! "dmq-ok"  (.@ dmq ok))
        (cf-assert-false! "sq2-ok"  (.@ sq2 ok)))

      ;; 3rd honest vote (did:b) reaches 3/4 = 75% quorum -> finalize & independently verify on cb
      (let ((db (quorum-submit-attestation! cp "tenant-a" 1 "did:b" "cluster-alpha" dig1 pdig1)))
        (cf-assert-true! "db-ok" (.@ db ok))
        (cf-assert-true! "db-q"  (.@ db quorum_reached)))
      (let* ((s1   (quorum-finalize-epoch-seal! cp "tenant-a" 1 dig1))
             (s1st (quorum-finalize-epoch-seal! cp "tenant-a" 1 dig1))
             (vxt  (quorum-verify-epoch-seal! cb s1 "tenant-other"))
             (v1   (quorum-verify-epoch-seal! cb s1 "tenant-a"))
             (vrep (quorum-verify-epoch-seal! cb s1 "tenant-a"))
             (bad  (validate QuorumEpochSeal
                             (.o ok: #t seal_id: (.@ s1 seal_id) tenant_id: "tenant-a" epoch: 2
                                 checkpoint_digest: "tampered" prev_seal_digest: (.@ s1 seal_digest)
                                 seal_digest: (.@ s1 seal_digest) quorum_count: 3 eligible_count: 4
                                 quorum_pct: 75 attestor_dids: (.@ s1 attestor_dids)
                                 rollback_bytes: 0 reason: "forged")))
             (vtam (quorum-verify-epoch-seal! cb bad "tenant-a")))
        (cf-assert-true!  "s1-ok"   (.@ s1 ok))
        (cf-assert-eq!    "s1-pct"  (.@ s1 quorum_pct) 75)
        (cf-assert-false! "s1-dup"  (.@ s1st ok))
        (cf-assert-false! "vxt-ok"  (.@ vxt ok))
        (cf-assert-true!  "v1-ok"   (and (.@ v1 ok) (.@ v1 seal_verified)))
        (cf-assert-false! "vrep-ok" (.@ vrep ok))
        (cf-assert-false! "vtam-ok" (.@ vtam ok))
        (cf-assert-true!  "vtam-t"  (.@ vtam tamper_detected))
        (cf-assert-eq!    "tip-eq"  (quorum-tenant-last-seal-digest cb "tenant-a") (.@ s1 seal_digest))
        ;; Chained Epoch 2 seal
        (quorum-submit-attestation! cp "tenant-a" 2 "did:p" "cluster-alpha" dig2 dig1)
        (quorum-submit-attestation! cp "tenant-a" 2 "did:a" "cluster-alpha" dig2 dig1)
        (quorum-submit-attestation! cp "tenant-a" 2 "did:b" "cluster-alpha" dig2 dig1)
        (let* ((s2 (quorum-finalize-epoch-seal! cp "tenant-a" 2 dig2))
               (v2 (quorum-verify-epoch-seal! cb s2 "tenant-a")))
          (cf-assert-true! "s2-ok" (.@ s2 ok))
          (cf-assert-eq!   "s2-ch" (.@ s2 prev_seal_digest) (.@ s1 seal_digest))
          (cf-assert-true! "v2-ok" (and (.@ v2 ok) (.@ v2 seal_verified)))
          (cf-assert-eq!   "ep2"   (quorum-tenant-last-epoch cb "tenant-a") 2)))

      ;; Telemetry counters exact sanity
      (cf-assert-eq! "cnt-att" (quorum-attestations-accepted cp) 7)
      (cf-assert-eq! "cnt-fin" (quorum-seals-finalized cp) 2)
      (cf-assert-eq! "cnt-ver" (quorum-seals-verified cb) 2)
      (cf-assert-eq! "cnt-eqv" (quorum-equivocations-contained cp) 1)
      (cf-assert-eq! "cnt-sub" (quorum-sub-quorum-drops cp) 2)
      (cf-assert-eq! "cnt-skw" (quorum-skew-drops cp) 2)
      (cf-assert-eq! "cnt-dup" (quorum-duplicate-drops cp) 1)
      (cf-assert-eq! "cnt-qdr" (quorum-quarantine-drops cp) 1)
      (cf-assert-eq! "cnt-xtd" (quorum-cross-tenant-drops cp) 1)
      (cf-assert-eq! "cnt-tam" (quorum-tamper-drops cb) 1)))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((c   (make-epoch-quorum-coordinator #f #f #f #f))
           (tid (string-append "t-" (number->string wid)))
           (ep  (fx+ 1 (fxmodulo iter 3))))
      (cf-assert-true! "p8-sealed" (epoch-quorum-consensus-sealed?))
      (cf-assert-eq!   "p8-reg"    (quorum-register-tenant-validators! c tid '("d1" "d2" "d3")) 3)
      (quorum-submit-attestation! c tid ep "d1" "cluster-alpha" "dig" "prev")
      (quorum-submit-attestation! c tid ep "d2" "cluster-alpha" "dig" "prev")
      (let ((s (quorum-finalize-epoch-seal! c tid ep "dig")))
        (cf-assert-true! "p8-seal" (.@ s ok)))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "frozenInvariantCount"))
          (bad?  (cf-state-bool st "subQuorumOrEquivocationAdmitted"))
          (seal? (cf-state-bool st "epochQuorumSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":invs") cnt 10)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (epoch-quorum-consensus-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEpochQuorumConsensusSafetySpec. args))
