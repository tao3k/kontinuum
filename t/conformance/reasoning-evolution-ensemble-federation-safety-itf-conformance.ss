;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/ensemble-federation.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation)

(include "conformance-funflow-runner.ss")

(def (%state-str code)
  (case code
    ((1) "federated")
    ((2) "subcluster-partitioned")
    ((3) "defederated-sovereign")
    (else "unknown-state")))

(def (%mk-policy name dl dd dh lazy ae mphy rzt rfs adi rpar mdr)
  (.o policy_name:               name
      mesh_degree_d:             dd
      mesh_degree_low:           dl
      mesh_degree_high:          dh
      gossip_lazy_factor:        lazy
      anti_entropy_interval_ms:  ae
      require_zero_trust_digest: rzt
      require_frozen_seal:       rfs
      allow_defederated_import:  adi
      require_parity_pct:        rpar
      max_drift_ppm:             mdr
      max_phys_mb:               mphy))

(.def (ReasoningEvolutionEnsembleFederationSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-ensemble-federation-safety"
  source-path:          "reasoning/evolution/ensemble-federation.ss"
  boundary-probe-id:    "reasoning-evolution-ensemble-federation-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-ensemble-federation-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes, O(1) lifecycle state set & zero-alloc identifier scanner
    (cf-assert-true!  "protos-sealed" (ensemble-federation-prototypes-sealed?))
    (cf-assert-true!  "st-fed"        (ensemble-lifecycle-state-valid? "federated"))
    (cf-assert-true!  "st-part"       (ensemble-lifecycle-state-valid? "subcluster-partitioned"))
    (cf-assert-true!  "st-defed"      (ensemble-lifecycle-state-valid? "defederated-sovereign"))
    (cf-assert-false! "st-bad"        (ensemble-lifecycle-state-valid? "rogue"))
    (cf-assert-false! "st-sym"        (ensemble-lifecycle-state-valid? 'federated))
    (cf-assert-true!  "id-ok"         (ensemble-identifier-valid? "cluster-alpha"))
    (cf-assert-false! "id-empty"      (ensemble-identifier-valid? ""))
    (cf-assert-false! "id-ctrl"       (ensemble-identifier-valid? "bad\x07;id"))
    (cf-assert-false! "id-non-str"    (ensemble-identifier-valid? 'cluster-alpha))

    ;; 2. Sealed overlay policy boundary corners
    (cf-assert-true!  "pol-base-ok"   (ensemble-overlay-policy-sealed? EnsembleOverlayPolicy.))
    (cf-assert-false! "pol-empty-nm"  (ensemble-overlay-policy-sealed? (%mk-policy "" 2 4 6 2 2000 512 #t #t #f 100 0)))
    (cf-assert-false! "pol-no-zt"     (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 512 #f #t #f 100 0)))
    (cf-assert-false! "pol-no-fs"     (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 512 #t #f #f 100 0)))
    (cf-assert-false! "pol-allow-def" (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 512 #t #t #t 100 0)))
    (cf-assert-false! "pol-bad-par"   (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 512 #t #t #f 99 0)))
    (cf-assert-false! "pol-bad-drft"  (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 512 #t #t #f 100 1)))
    (cf-assert-false! "pol-zero-mb"   (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 0 #t #t #f 100 0)))
    (cf-assert-false! "pol-hi-mb"     (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 2000 513 #t #t #f 100 0)))
    (cf-assert-false! "pol-zero-lazy" (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 0 2000 512 #t #t #f 100 0)))
    (cf-assert-false! "pol-zero-ae"   (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 4 6 2 0 512 #t #t #f 100 0)))
    (cf-assert-false! "pol-zero-dlo"  (ensemble-overlay-policy-sealed? (%mk-policy "p" 0 4 6 2 2000 512 #t #t #f 100 0)))
    (cf-assert-false! "pol-dlo-gt-d"  (ensemble-overlay-policy-sealed? (%mk-policy "p" 5 4 6 2 2000 512 #t #t #f 100 0)))
    (cf-assert-false! "pol-d-gt-dhi"  (ensemble-overlay-policy-sealed? (%mk-policy "p" 2 7 6 2 2000 512 #t #t #f 100 0)))

    ;; 3. Live overlay lifecycle: join, bridge, sovereign defederate, refederate & Stage 0 gates
    (let* ((mpath "/tmp/kontinuum_ensemble_federation_conformance_manifest.json")
           (reg   (make-lineage-registry "ens-conf" EnsembleOverlayPolicySpec
                    (list (cons "overlay" EvolvableEnsembleOverlayPolicy.))
                    manifest-path: mpath)))
      (cf-assert-true! "ctor-bad-reg" (cf-rejects-error? (lambda () (make-ensemble-overlay 'bad-reg))))
      (cf-assert-true! "ctor-bad-nid" (cf-rejects-error? (lambda () (make-ensemble-overlay reg node-id: ""))))
      (cf-assert-true! "ctor-bad-cid" (cf-rejects-error? (lambda () (make-ensemble-overlay reg subcluster-id: ""))))
      (cf-assert-true! "ctor-bad-st"  (cf-rejects-error? (lambda () (make-ensemble-overlay reg initial-state: "bogus"))))
      (let ((ov (make-ensemble-overlay reg node-id: "node-a" subcluster-id: "cluster-a" peers: '("peer-1" "peer-2"))))
        (cf-assert-true! "is-ov"     (ensemble-overlay? ov))
        (let ((st0 (ensemble-overlay-status ov)))
          (cf-assert-eq! "st0-ep"    (.@ st0 federation_epoch) 1)
          (cf-assert-eq! "st0-peers" (length (.@ st0 mesh_peers)) 2))
        (let ((tj-bad (ensemble-join-subcluster! ov "")))
          (cf-assert-false! "join-empty-rej" (.@ tj-bad ok)))
        (let ((tj (ensemble-join-subcluster! ov "cluster-b" '("peer-3"))))
          (cf-assert-true! "join-ok" (.@ tj ok))
          (cf-assert-eq!   "join-st" (.@ tj next_state) "subcluster-partitioned")
          (cf-assert-eq!   "join-ep" (.@ tj federation_epoch) 2))
        (let ((tb-self (ensemble-bridge-subclusters! ov "cluster-b" #t))
              (tb-open (ensemble-bridge-subclusters! ov "cluster-c" #t)))
          (cf-assert-false! "bridge-self-rej" (.@ tb-self ok))
          (cf-assert-true!  "bridge-open-ok"  (.@ tb-open ok))
          (cf-assert-eq!    "bridge-open-st"  (.@ tb-open next_state) "federated"))
        ;; Stage 0 invalid-source-subcluster & unbridged partition block
        (let* ((bun   (ensemble-export-gossip ov))
               (r-inv (ensemble-receive-gossip! ov bun "" (lambda (_t _c) #f)))
               (r-prt (ensemble-receive-gossip! ov bun "cluster-z" (lambda (_t _c) #f))))
          (cf-assert-false! "s0-inv-admit" (.@ r-inv stage_zero_admitted))
          (cf-assert-eq!    "s0-inv-rsn"   (.@ r-inv stage_zero_reason) "invalid-source-subcluster")
          (cf-assert-false! "s0-prt-admit" (.@ r-prt stage_zero_admitted))
          (cf-assert-eq!    "s0-prt-rsn"   (.@ r-prt stage_zero_reason) "subcluster-partition-blocked"))
        ;; Sovereign defederation: reject empty reason, silence outbound & block inbound
        (cf-assert-true! "defed-bad-rsn" (cf-rejects-error? (lambda () (ensemble-defederate! ov ""))))
        (let ((td (ensemble-defederate! ov "audit-detach")))
          (cf-assert-true! "defed-ok" (.@ td ok))
          (cf-assert-eq!   "defed-st" (.@ td next_state) "defederated-sovereign"))
        (let* ((ebun  (ensemble-export-gossip ov))
               (r-def (ensemble-receive-gossip! ov ebun "cluster-b" (lambda (_t _c) #f)))
               (st-d  (ensemble-overlay-status ov)))
          (cf-assert-eq!    "defed-out-empty" (length (.@ ebun envelopes)) 0)
          (cf-assert-false! "defed-in-block"  (.@ r-def stage_zero_admitted))
          (cf-assert-eq!    "defed-in-rsn"    (.@ r-def stage_zero_reason) "defederated-sovereign")
          (cf-assert-eq!    "defed-ihave"     (length (.@ st-d ihave_digests)) 0)
          (cf-assert-true!  "defed-silenced"  (fx>= (.@ st-d outbound_silenced_count) 1)))
        ;; Refederate rejects empty cluster and succeeds on valid cluster
        (let ((tr-bad (ensemble-refederate! ov ""))
              (tr-ok  (ensemble-refederate! ov "cluster-a" '("peer-1"))))
          (cf-assert-false! "refed-bad" (.@ tr-bad ok))
          (cf-assert-true!  "refed-ok"  (.@ tr-ok ok))
          (cf-assert-eq!    "refed-st"  (.@ tr-ok next_state) "federated")))
      (when (file-exists? mpath) (delete-file mpath))))

  state-check!:
  (lambda (st _idx)
    (let* ((sc  (cf-jint (cf-jref st "stateCode")))
           (dl  (cf-jint (cf-jref st "degreeLow")))
           (dd  (cf-jint (cf-jref st "degreeD")))
           (dh  (cf-jint (cf-jref st "degreeHigh")))
           (mp  (cf-jint (cf-jref st "maxPhysMb")))
           (adi (cf-jbool (cf-jref st "allowDefedImport")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (pol (%mk-policy "state-pol" dl dd dh 2 2000 mp #t #t adi 100 0)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-state-ok"  (ensemble-lifecycle-state-valid? (%state-str sc)))
      (cf-assert-true!  "st-pol-ok"    (ensemble-overlay-policy-sealed? pol))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((sc  (fx+ 1 (fxmodulo (fx+ wid it) 3)))
           (st  (%state-str sc))
           (dl  (fx+ 1 (fxmodulo wid 2)))
           (dd  (fx+ dl 1))
           (dh  (fx+ dd 2))
           (pol (%mk-policy "par-pol" dl dd dh 2 1000 256 #t #t #f 100 0)))
      (cf-assert-true! "w-protos" (ensemble-federation-prototypes-sealed?))
      (cf-assert-true! "w-state"  (ensemble-lifecycle-state-valid? st))
      (cf-assert-true! "w-id"     (ensemble-identifier-valid? "cluster-alpha"))
      (cf-assert-true! "w-pol"    (ensemble-overlay-policy-sealed? pol))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sc  (cf-jint (cf-jref final-st "stateCode")))
           (dl  (cf-jint (cf-jref final-st "degreeLow")))
           (dd  (cf-jint (cf-jref final-st "degreeD")))
           (dh  (cf-jint (cf-jref final-st "degreeHigh")))
           (mp  (cf-jint (cf-jref final-st "maxPhysMb")))
           (adi (cf-jbool (cf-jref final-st "allowDefedImport")))
           (pol (%mk-policy "atk-pol" dl dd dh 2 2000 mp #t #t adi 100 0)))
      (cf-assert-false! "atk-st-rej"  (ensemble-lifecycle-state-valid? (%state-str sc)))
      (cf-assert-false! "atk-pol-rej" (ensemble-overlay-policy-sealed? pol))
      (cf-assert-false! "atk-id-rej"  (ensemble-identifier-valid? "")))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionEnsembleFederationSafetySpec. args))
