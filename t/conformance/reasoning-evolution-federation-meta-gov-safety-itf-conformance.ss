;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/federation-meta-governance.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/federation-meta-governance)

(include "conformance-funflow-runner.ss")

(defstruct %mock-meta-tx (did-str) transparent: #t)
(defmethod {did %mock-meta-tx} (lambda (self) (%mock-meta-tx-did-str self)))
(defmethod {actor-host %mock-meta-tx} (lambda (_self) #f))
(defmethod {listen! %mock-meta-tx} (lambda (_self _addr) #f))
(defmethod {connect! %mock-meta-tx} (lambda (_self _pdid _addrs) #f))
(defmethod {disconnect-peer! %mock-meta-tx} (lambda (_self _pdid) (void)))
(defmethod {set-disconnect-hook! %mock-meta-tx} (lambda (_self _hook) (void)))
(defmethod {listen-data! %mock-meta-tx} (lambda (_self _addr _lanes) '()))
(defmethod {connect-data! %mock-meta-tx} (lambda (_self _pdid _addrs) #f))
(defmethod {send-raw-slab! %mock-meta-tx} (lambda (_self _p _a _t _s _b _u) (void)))
(defmethod {recycle-rx-slab! %mock-meta-tx} (lambda (_self _buf) #t))

(def (%mk-live-meta-gov)
  (let* ((host (make-%mock-meta-tx "did:kont:meta-host"))
         (reg  (make-lineage-registry "w69-meta-reg" FederationMetaGovernancePolicySpec
                 (list (cons "federation-meta-governance-default" EvolvableFederationMetaGovernancePolicy.))
                 manifest-path: "/tmp/w69-meta-reg.json"))
         (ov   (make-ensemble-overlay reg node-id: "did:kont:meta-host" subcluster-id: "sub-alpha"))
         (led  (make-peer-score-ledger local-peer-id: "did:kont:meta-host"))
         (wn   (make-ensemble-wire-node host ov led (lambda (_c) (.o score_milli: 2000))))
         (gov  (make-federation-meta-governor host wn ov led local-subcluster: "sub-alpha")))
    (values gov reg led ov)))

(def %p8-shared-gov
  (let-values (((gov _reg _led _ov) (%mk-live-meta-gov)))
    (meta-governor-register-tenant-sla! gov "t-p8" "did:kont:t-p8-auth" tail-budget-ms: 50)
    gov))

(.def (ReasoningEvolutionFederationMetaGovSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-federation-meta-gov-safety"
  source-path:          "reasoning/evolution/federation-meta-governance.ss"
  boundary-probe-id:    "reasoning-evolution-federation-meta-gov-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-federation-meta-gov-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed Domain 13 POO prototypes, pure policy-safe? & classify-incident
    (cf-assert-true!  "sealed"    (federation-meta-governance-sealed?))
    (cf-assert-true!  "pol-obj"   (object? FederationMetaGovernancePolicy.))
    (cf-assert-true!  "evo-obj"   (object? EvolvableFederationMetaGovernancePolicy.))
    (cf-assert-true!  "con-obj"   (object? FederationMetaGovernanceContract.))
    (cf-assert-eq!    "frozen-10" (length (.@ EvolvableFederationMetaGovernancePolicy. frozen_slots)) 10)
    (cf-assert-true!  "safe-def"  (meta-governor-policy-safe? EvolvableFederationMetaGovernancePolicy.))
    (cf-assert-false! "safe-non"  (meta-governor-policy-safe? 'not-an-obj))
    (let ((bad-pol (.o (:: @ [FederationMetaGovernancePolicy.]) forbid_unilateral_seal_override: #f)))
      (cf-assert-false! "safe-bad" (meta-governor-policy-safe? bad-pol)))
    (cf-assert-true! "sev-cc"  (string=? (meta-governor-classify-incident 120 60 #t) "critical-compound"))
    (cf-assert-true! "sev-byz" (string=? (meta-governor-classify-incident 40  60 #t) "high-byzantine"))
    (cf-assert-true! "sev-sla" (string=? (meta-governor-classify-incident 120 60 #f) "high-sla-breach"))
    (cf-assert-true! "sev-adv" (string=? (meta-governor-classify-incident 40  60 #f) "advisory"))

    ;; 2. Domain 13 online evolution
    (let-values (((msum mchamp trials)
                  (evolution-evolve-federation-meta-governance-policy!
                    snapshot-path: "/tmp/w69-meta-gov-evo.json"
                    incidents-handled: 2 byzantine-contained: 2 slabs-healed: 2 defederated-trips: 1)))
      (cf-assert-true! "evo-sum"   (object? msum))
      (cf-assert-true! "evo-ch"    (meta-governor-policy-safe? mchamp))
      (cf-assert-true! "evo-tr"    (pair? trials))
      (cf-assert-true! "evo-spd"   (> (.@ msum champion_speedup_milli) 1600)))

    ;; 3. Live governor: SRFI-226 zero-byte gates 0a/0b/0c/0d, Byzantine containment, sovereign trip, restore & co-evolve
    (let-values (((gov reg led _ov) (%mk-live-meta-gov)))
      (cf-assert-true! "gov?" (federation-meta-governor? gov))
      (meta-governor-register-tenant-sla! gov "tenant-alpha" "did:kont:tenant-alpha" tail-budget-ms: 60)

      ;; Gate 0a: Unilateral seal override rejected 0 B
      (let ((r0a (meta-governor-handle-compound-incident!
                   gov "inc-0a" "tenant-alpha" "did:kont:meta-host"
                   observed-tail-ms: 80 tamper-seal-attempt: #t)))
        (cf-assert-false! "g0a-ok"   (.@ r0a ok))
        (cf-assert-eq!    "g0a-rb"   (.@ r0a rollback_bytes) 0)
        (cf-assert-true!  "g0a-rsn"  (string=? (.@ r0a reason) "unilateral-seal-override-forbidden"))
        (cf-assert-eq!    "g0a-drop" (meta-governor-seal-override-drops gov) 1))

      ;; Gate 0b: Quarantined coordinator rejected 0 B
      (gossip-ledger-apply-penalty! led "did:kont:bad-coord" "sub-alpha" -500)
      (let ((r0b (meta-governor-handle-compound-incident!
                   gov "inc-0b" "tenant-alpha" "did:kont:bad-coord"
                   observed-tail-ms: 80)))
        (cf-assert-false! "g0b-ok"   (.@ r0b ok))
        (cf-assert-true!  "g0b-rsn"  (string=? (.@ r0b reason) "quarantined-coordinator-forbidden"))
        (cf-assert-eq!    "g0b-drop" (meta-governor-quarantine-drops gov) 1))

      ;; Gate 0c: Cross-tenant SLA bleed rejected 0 B
      (let ((r0c (meta-governor-handle-compound-incident!
                   gov "inc-0c" "tenant-alpha" "did:kont:other-tenant"
                   observed-tail-ms: 80)))
        (cf-assert-false! "g0c-ok"   (.@ r0c ok))
        (cf-assert-true!  "g0c-rsn"  (string=? (.@ r0c reason) "cross-tenant-sla-bleed-forbidden"))
        (cf-assert-eq!    "g0c-drop" (meta-governor-cross-tenant-drops gov) 1))

      ;; Advisory incident within SLA succeeds cleanly
      (let ((radv (meta-governor-handle-compound-incident!
                    gov "inc-adv" "tenant-alpha" "did:kont:tenant-alpha"
                    observed-tail-ms: 40)))
        (cf-assert-true! "adv-ok"  (.@ radv ok))
        (cf-assert-true! "adv-rsn" (string=? (.@ radv reason) "incident-monitored-within-sla")))

      ;; Step 1+2: Contain 3 Byzantine peers -> reaches threshold 3 -> trips defederated-sovereign
      (let ((rbyz (meta-governor-handle-compound-incident!
                    gov "inc-byz" "tenant-alpha" "did:kont:meta-host"
                    observed-tail-ms: 120
                    byzantine-peers: '(("did:kont:evil-1" "sub-alpha" "poison-1")
                                       ("did:kont:evil-2" "sub-alpha" "poison-2")
                                       ("did:kont:evil-3" "sub-alpha" "poison-3")))))
        (cf-assert-true! "byz-ok"   (.@ rbyz ok))
        (cf-assert-true! "byz-def"  (.@ rbyz defederated_tripped))
        (cf-assert-eq!   "byz-cnt"  (meta-governor-byzantine-contained gov) 3)
        (cf-assert-eq!   "def-trip" (meta-governor-defederated-trips gov) 1)
        (cf-assert-eq!   "healed-0" (meta-governor-slabs-healed gov) 0))

      ;; Gate 0d: Foreign export while defederated-sovereign rejected 0 B
      (let ((r0d (meta-governor-handle-compound-incident!
                   gov "inc-0d" "tenant-alpha" "did:kont:meta-host"
                   observed-tail-ms: 50 allow-foreign-export: #t)))
        (cf-assert-false! "g0d-ok"   (.@ r0d ok))
        (cf-assert-true!  "g0d-rsn"  (string=? (.@ r0d reason) "defederated-sla-export-forbidden"))
        (cf-assert-eq!    "g0d-drop" (meta-governor-defederated-drops gov) 1))

      ;; Restore federation: rejects uncontained active peer, succeeds when all listed are contained
      (let ((rst-bad (meta-governor-restore-federation! gov verify-peer-dids: '("did:kont:still-active")))
            (rst-ok  (meta-governor-restore-federation! gov verify-peer-dids: '("did:kont:evil-1" "did:kont:evil-2"))))
        (cf-assert-false! "rst-bad-ok" (.@ rst-bad ok))
        (cf-assert-eq!    "rst-bad-n"  (.@ rst-bad active_byzantine_peers) 1)
        (cf-assert-true!  "rst-ok-ok"  (.@ rst-ok ok))
        (cf-assert-true!  "rst-ok-r"   (string=? (.@ rst-ok reason) "sovereign-federation-restored")))

      ;; Co-evolve: succeeds because incident count >= 3 (and verify below-threshold rejection on fresh governor)
      (let-values (((gov2 reg2 _l2 _o2) (%mk-live-meta-gov)))
        (let ((ce-low (meta-governor-co-evolve! gov2 reg2 snapshot-path: "/tmp/w69-ce-low.json")))
          (cf-assert-false! "ce-low-ok" (.@ ce-low ok))
          (cf-assert-true!  "ce-low-r"  (string=? (.@ ce-low reason) "incident-threshold-not-reached"))))
      (let ((ce-ok (meta-governor-co-evolve! gov reg snapshot-path: "/tmp/w69-ce-ok.json")))
        (cf-assert-true! "ce-ok"    (.@ ce-ok ok))
        (cf-assert-true! "ce-spd"   (> (.@ ce-ok meta_speedup_milli) 1600))
        (cf-assert-true! "ce-pol"   (meta-governor-policy-safe? (meta-governor-policy gov)))
        (cf-assert-true! "ce-reps"  (>= (length (meta-governor-incident-reports gov)) 6)))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-sealed" (federation-meta-governance-sealed?))
    (cf-assert-true! "p8-safe"   (meta-governor-policy-safe? EvolvableFederationMetaGovernancePolicy.))
    (cf-assert-true! "p8-sev"    (string=? (meta-governor-classify-incident (fx+ 70 wid) 50 #t) "critical-compound"))
    (cf-assert-eq!   "p8-byz0"   (meta-governor-byzantine-contained %p8-shared-gov) 0)
    (cf-assert-eq!   "p8-def0"   (meta-governor-defederated-trips %p8-shared-gov) 0)
    (cf-assert-eq!   "p8-ov0"    (meta-governor-seal-override-drops %p8-shared-gov) 0))

  check-state!:
  (lambda (st tag)
    (let ((frz   (cf-state-int  st "frozenSlots"))
          (byz   (cf-state-int  st "byzantineContained"))
          (ovr?  (cf-state-bool st "sealOverrideBypass"))
          (xtb?  (cf-state-bool st "crossTenantBleedBypass"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":frz")  frz 10)
      (cf-assert-true!  (string-append tag ":byz")  (fx>= byz 0))
      (cf-assert-false! (string-append tag ":no-ovr") ovr?)
      (cf-assert-false! (string-append tag ":no-xtb") xtb?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (federation-meta-governance-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionFederationMetaGovSafetySpec. args))
