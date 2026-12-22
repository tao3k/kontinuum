;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Native Certified Delimited-Continuation Distributed EMMU Effect
;;; Orchestrator (`runtime/residency/features/certified-orchestrator/orchestrator.ss`,
;;; formal contract).
;;;
;;; Demonstrates the full architectural payoff of Kontinuum's Pure Gerbil-Scheme
;;; vs Minimal-C boundary: because all 7 distributed & durable EMMU domains
;;; carry ZERO custom `csrc/ffi-*` imports (`c-kont-*` absent), Kontinuum's
;;; compile-time `with-certified-effects` and `with-certified-frame` macros
;;; certify:
;;;   1. Zero-capture `'tail` direct path routing (Bloom + Affinity + SHA-256 Seal).
;;;   2. Zero-capture `'fast-abort` fail-closed failover guards (Quorum + Reconcile).
;;;   3. Migration-transparent `'full` resumable peer evacuation with
;;;      `opaque-top? = #f`, deterministic FNV-64 `code-digest`, 60-bit atomic
;;;      epoch ABA-free CAS (`invalidate-effect-k!`), and speculative peer
;;;      forking (`fork-effect-k!`).

(import "./types.ss"
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec)

(export
        (interface-out CertifiedOrchestratorIface)
        make-certified-orchestrator-iface +emmu-certified-schema-epoch+
        emmu-certified-tail-manifest
        emmu-certified-failover-guard-manifest
        emmu-certified-migration-manifest
        run-emmu-certified-tail-routing
        run-emmu-certified-failover-guard
        CertifiedEvacuationSession
        CertifiedEvacuationSession?
        CertifiedEvacuationSession-session-id
        CertifiedEvacuationSession-tenant-domain
        CertifiedEvacuationSession-epoch
        CertifiedEvacuationSession-effect-k
        CertifiedEvacuationSession-descriptor
        CertifiedEvacuationSession-code-digest
        CertifiedEvacuationSession-registry
        start-emmu-certified-evacuation-migration
        emmu-certified-evacuation-transparent?
        emmu-certified-evacuation-migration-admitted?
        resume-emmu-certified-evacuation-migration!
        fork-emmu-certified-evacuation-shadow!
        invalidate-emmu-certified-evacuation!)

(def +emmu-certified-schema-epoch+ 1)

;; Compile-time certified manifests (zero runtime hash-table scans).
(def (emmu-certified-tail-manifest)
  (certified-effects-manifest
    ((bloom-probe     (req k)
       (k (emmu-bloom-contains-prefix? (vector-ref req 0) (vector-ref req 1) (vector-ref req 2))))
     (affinity-score  (req k)
       (k (let-values (((ok? http dec score pfx reason)
                        (topology-governor-score-affinity-pure
                          (vector-ref req 0) (vector-ref req 1) (vector-ref req 2)
                          (vector-ref req 3) (vector-ref req 4) (vector-ref req 5)
                          (vector-ref req 6) (vector-ref req 7) (vector-ref req 8)
                          (vector-ref req 9) (vector-ref req 10) (vector-ref req 11))))
            (list ok? http dec score pfx reason))))
     (checkpoint-seal (rec k)
       (k (let-values (((ok? hex) (seal-durable-checkpoint-record rec)))
            (cons ok? hex)))))))

(def (emmu-certified-failover-guard-manifest)
  (certified-effects-manifest
    ((quorum-check (req k)
       (k (let-values (((ok? http st reason term)
                        (cluster-quorum-evaluate-lease-pure
                          (vector-ref req 0) (vector-ref req 1) (vector-ref req 2)
                          (vector-ref req 3) (vector-ref req 4) (vector-ref req 5)
                          (vector-ref req 6) (vector-ref req 7) (vector-ref req 8))))
            (list ok? http st reason term))))
     (reconcile-check (req k)
       (k (let-values (((ok? http out quar wt we)
                        (federated-reconciler-reconcile-split-brain-pure
                          (vector-ref req 0) (vector-ref req 1) (vector-ref req 2)
                          (vector-ref req 3) (vector-ref req 4) (vector-ref req 5)
                          (vector-ref req 6) (vector-ref req 7))))
            (list ok? http out quar wt we))))
     (fail-closed (err _k)
       (list 'aborted (car err) (cdr err))))))

(def (emmu-certified-migration-manifest)
  (certified-effects-manifest
    ((await-peer-evac (payload k)
       (list 'suspended payload k)))))

;; 1. Zero-capture `'tail` certified routing + durable SHA-256 checkpoint seal.
(def (run-emmu-certified-tail-routing
       tenant-domain session-id bloom-hex prefix-hi prefix-lo
       shared-pfx total-pfx free-kv min-kv active-s max-s
       geom-digest epoch-gen total-tokens committed-seq chunk-tokens)
  (with-certified-effects
    ((bloom-probe (req k)
       (k (emmu-bloom-contains-prefix? (vector-ref req 0) (vector-ref req 1) (vector-ref req 2))))
     (affinity-score (req k)
       (k (let-values (((ok? http dec score pfx reason)
                        (topology-governor-score-affinity-pure
                          (vector-ref req 0) (vector-ref req 1) (vector-ref req 2)
                          (vector-ref req 3) (vector-ref req 4) (vector-ref req 5)
                          (vector-ref req 6) (vector-ref req 7) (vector-ref req 8)
                          (vector-ref req 9) (vector-ref req 10) (vector-ref req 11))))
            (list ok? http dec score pfx reason))))
     (checkpoint-seal (rec k)
       (k (let-values (((ok? hex) (seal-durable-checkpoint-record rec)))
            (cons ok? hex)))))
    (let* ((hit? (perform! 'bloom-probe (vector bloom-hex prefix-hi prefix-lo)))
           (aff  (perform! 'affinity-score
                   (vector tenant-domain shared-pfx total-pfx free-kv min-kv
                           active-s max-s #t #f #f 6000 4000)))
           (skh  (compute-dsc-session-key-hash session-id))
           (rec  (make-DurableCheckpointRecord
                   session-id tenant-domain skh epoch-gen total-tokens
                   committed-seq chunk-tokens 4096 1000 300000 #f #f geom-digest ""))
           (seal (perform! 'checkpoint-seal rec)))
      `((dispatch-kind . tail)
        (bloom-hit? . ,hit?)
        (affinity-admitted? . ,(list-ref aff 0))
        (affinity-http . ,(list-ref aff 1))
        (affinity-score-bps . ,(list-ref aff 3))
        (seal-ok? . ,(car seal))
        (seal-sha256 . ,(cdr seal))))))

;; 2. Zero-capture `'fast-abort` fail-closed failover guard.
(def (run-emmu-certified-failover-guard
       tenant-domain cluster-size votes-granted current-votes
       cur-term proposed-term cand-hash ttl-ms
       term-a epoch-a phase-a term-b epoch-b phase-b digests-eq?)
  (with-certified-effects
    ((quorum-check (req k)
       (k (let-values (((ok? http st reason term)
                        (cluster-quorum-evaluate-lease-pure
                          (vector-ref req 0) (vector-ref req 1) (vector-ref req 2)
                          (vector-ref req 3) (vector-ref req 4) (vector-ref req 5)
                          (vector-ref req 6) (vector-ref req 7) (vector-ref req 8))))
            (list ok? http st reason term))))
     (reconcile-check (req k)
       (k (let-values (((ok? http out quar wt we)
                        (federated-reconciler-reconcile-split-brain-pure
                          (vector-ref req 0) (vector-ref req 1) (vector-ref req 2)
                          (vector-ref req 3) (vector-ref req 4) (vector-ref req 5)
                          (vector-ref req 6) (vector-ref req 7))))
            (list ok? http out quar wt we))))
     (fail-closed (err _k)
       `((admitted? . #f)
         (aborted? . #t)
         (dispatch-kind . fast-abort)
         (http-status . ,(car err))
         (reason . ,(cdr err)))))
    (let ((q (perform! 'quorum-check
               (vector tenant-domain cluster-size votes-granted current-votes
                       #f cur-term proposed-term cand-hash ttl-ms))))
      (unless (list-ref q 0)
        (perform! 'fail-closed (cons (list-ref q 1) (list-ref q 3))))
      (let ((r (perform! 'reconcile-check
                 (vector tenant-domain term-a epoch-a phase-a
                         term-b epoch-b phase-b digests-eq?))))
        (unless (list-ref r 0)
          (perform! 'fail-closed (cons (list-ref r 1) (list-ref r 2))))
        `((admitted? . #t)
          (aborted? . #f)
          (dispatch-kind . fast-abort)
          (http-status . 200)
          (quorum-term . ,(list-ref q 4))
          (reconcile-outcome . ,(list-ref r 2))
          (quarantined? . ,(list-ref r 3))
          (winner-term . ,(list-ref r 4))
          (winner-epoch . ,(list-ref r 5)))))))

;; 3. Transparent Resumable `'full` Certified Evacuation & Peer Migration.
;; Pure whitelisted helper called inside `with-certified-frame` (zero FFI -> `opaque-top? = #f`!).
(def (%pure-emmu-evac-seal-step tenant-domain session-id target-peer-id
                                geom-digest epoch-gen total-tokens
                                committed-seq chunk-tokens)
  (let* ((skh (compute-dsc-session-key-hash session-id))
         (rec (make-DurableCheckpointRecord
                session-id tenant-domain skh epoch-gen total-tokens
                committed-seq chunk-tokens 4096 1000 300000 #f #f geom-digest "")))
    (let-values (((ok? hex) (seal-durable-checkpoint-record rec)))
      `((migrated? . ,ok?)
        (session-id . ,session-id)
        (tenant-domain . ,tenant-domain)
        (target-peer . ,target-peer-id)
        (epoch-gen . ,epoch-gen)
        (committed-seq . ,committed-seq)
        (seal-sha256 . ,hex)))))

(defstruct CertifiedEvacuationSession
  (session-id
   tenant-domain
   epoch
   effect-k
   descriptor
   code-digest
   registry)
  final: #t)

(def (start-emmu-certified-evacuation-migration
       tenant-domain session-id geom-digest epoch-gen
       total-tokens committed-seq chunk-tokens
       cont-epoch: (cont-epoch 1)
       registry: (custom-reg #f))
  (let ((reg (or custom-reg (default-continuation-registry)))
        (captured-k #f))
    (with-continuation-registry reg
      (lambda ()
        (with-continuation-epoch cont-epoch
          (lambda ()
            (with-effect-handlers
              (make-effect-handler-table
                (cons 'await-peer-evac
                      (lambda (_payload ek)
                        (set! captured-k ek)
                        (park-effect-k! reg ek)
                        'parked)))
              (lambda ()
                (with-certified-frame
                  (1 (%pure-emmu-evac-seal-step
                      topology-governor-score-affinity-pure
                      federated-reconciler-plan-batch-evac-pure)
                     ("EMMU-PREFIX-BLOOM" "EMMU-QUORUM-TERM"))
                  (with-demand-read-at "EMMU-PREFIX-BLOOM" 1
                    (lambda ()
                      (with-demand-read-at "EMMU-QUORUM-TERM" 2
                        (lambda ()
                          (let ((target-peer (perform! 'await-peer-evac session-id)))
                            (%pure-emmu-evac-seal-step
                              tenant-domain session-id target-peer
                              geom-digest (+ epoch-gen 1) total-tokens
                              committed-seq chunk-tokens)))))))))))))
    (let* ((desc (effect-continuation-demand captured-k))
           (dig  (frame-demand-descriptor-code-digest desc)))
      (make-CertifiedEvacuationSession
        session-id tenant-domain cont-epoch captured-k desc dig reg))))

(def (emmu-certified-evacuation-transparent? (sess : CertifiedEvacuationSession))
  (not (frame-demand-descriptor-opaque-top?
         (CertifiedEvacuationSession-descriptor sess))))

(def (emmu-certified-evacuation-migration-admitted?
       (sess : CertifiedEvacuationSession)
       expected-digest: (exp-dig #f)
       schema-epoch: (s-ep +emmu-certified-schema-epoch+))
  (let ((desc (CertifiedEvacuationSession-descriptor sess))
        (dig  (or exp-dig (CertifiedEvacuationSession-code-digest sess))))
    (frame-migration-admitted? desc dig s-ep)))

(def (resume-emmu-certified-evacuation-migration!
       (sess : CertifiedEvacuationSession)
       target-peer-id
       expected-digest: (exp-dig #f)
       schema-epoch: (s-ep +emmu-certified-schema-epoch+))
  (let ((ek (CertifiedEvacuationSession-effect-k sess)))
    (cond
     ((not (emmu-certified-evacuation-transparent? sess))
      (values #f 409 `((error . "opaque-continuation-frame"))))
     ((not (emmu-certified-evacuation-migration-admitted?
             sess expected-digest: exp-dig schema-epoch: s-ep))
      (values #f 409 `((error . "migration-schema-or-digest-mismatch"))))
     ((effect-continuation-dirty? ek)
      (values #f 409 `((error . "continuation-invalidated-dirty"))))
     ((not (= (effect-continuation-state ek) +EFFECT-K-PENDING+))
      (values #f 409 `((error . "continuation-already-consumed"))))
     (else
      (with-catch
        (lambda (_e)
          (values #f 409 `((error . "continuation-resume-rejected"))))
        (lambda ()
          (let ((res (resume-effect-k! ek target-peer-id)))
            (values #t 200 res))))))))

(def (fork-emmu-certified-evacuation-shadow!
       (sess : CertifiedEvacuationSession)
       shadow-peer-id)
  (let ((ek (CertifiedEvacuationSession-effect-k sess)))
    (if (or (effect-continuation-dirty? ek)
            (not (= (effect-continuation-state ek) +EFFECT-K-PENDING+)))
      (values #f 409 `((error . "cannot-fork-consumed-or-dirty")))
      (with-catch
        (lambda (_e)
          (values #f 409 `((error . "continuation-fork-rejected"))))
        (lambda ()
          (let ((shadow-k (clone-effect-k! ek)))
            (if (not (effect-continuation? shadow-k))
              (values #f 409 `((error . "continuation-clone-rejected") (reason . ,shadow-k)))
              (let ((res (resume-effect-k! shadow-k shadow-peer-id)))
                (values #t 200 res)))))))))

(def (invalidate-emmu-certified-evacuation! (sess : CertifiedEvacuationSession))
  (invalidate-effect-k! (CertifiedEvacuationSession-effect-k sess)))

(defstruct %certified-orchestrator-adapter () final: #t)

(defmethod {schema-epoch %certified-orchestrator-adapter}
  (lambda (_self) +emmu-certified-schema-epoch+))
(defmethod {tail-manifest %certified-orchestrator-adapter}
  (lambda (_self) (emmu-certified-tail-manifest)))
(defmethod {failover-guard-manifest %certified-orchestrator-adapter}
  (lambda (_self) (emmu-certified-failover-guard-manifest)))
(defmethod {migration-manifest %certified-orchestrator-adapter}
  (lambda (_self) (emmu-certified-migration-manifest)))
(defmethod {run-tail-routing %certified-orchestrator-adapter}
  (lambda (_self tenant-domain session-id bloom-hex prefix-hi prefix-lo
                 shared-pfx total-pfx free-kv min-kv active-s max-s
                 geom-digest epoch-gen total-tokens committed-seq chunk-tokens)
    (run-emmu-certified-tail-routing
      tenant-domain session-id bloom-hex prefix-hi prefix-lo
      shared-pfx total-pfx free-kv min-kv active-s max-s
      geom-digest epoch-gen total-tokens committed-seq chunk-tokens)))
(defmethod {run-failover-guard %certified-orchestrator-adapter}
  (lambda (_self tenant-domain cluster-size votes-granted current-votes
                 cur-term proposed-term cand-hash ttl-ms
                 term-a epoch-a phase-a term-b epoch-b phase-b digests-eq?)
    (run-emmu-certified-failover-guard
      tenant-domain cluster-size votes-granted current-votes
      cur-term proposed-term cand-hash ttl-ms
      term-a epoch-a phase-a term-b epoch-b phase-b digests-eq?)))
(defmethod {start-evacuation-migration %certified-orchestrator-adapter}
  (lambda (_self tenant-domain session-id geom-digest epoch-gen
                 total-tokens committed-seq chunk-tokens cont-epoch)
    (start-emmu-certified-evacuation-migration
      tenant-domain session-id geom-digest epoch-gen
      total-tokens committed-seq chunk-tokens
      cont-epoch: cont-epoch)))
(defmethod {evacuation-transparent? %certified-orchestrator-adapter}
  (lambda (_self sess) (emmu-certified-evacuation-transparent? sess)))
(defmethod {evacuation-migration-admitted? %certified-orchestrator-adapter}
  (lambda (_self sess exp-dig schema-epoch)
    (emmu-certified-evacuation-migration-admitted?
      sess expected-digest: exp-dig schema-epoch: schema-epoch)))
(defmethod {resume-evacuation-migration! %certified-orchestrator-adapter}
  (lambda (_self sess target-peer-id exp-dig schema-epoch)
    (resume-emmu-certified-evacuation-migration!
      sess target-peer-id expected-digest: exp-dig schema-epoch: schema-epoch)))
(defmethod {fork-evacuation-shadow! %certified-orchestrator-adapter}
  (lambda (_self sess shadow-peer-id)
    (fork-emmu-certified-evacuation-shadow! sess shadow-peer-id)))
(defmethod {invalidate-evacuation! %certified-orchestrator-adapter}
  (lambda (_self sess) (invalidate-emmu-certified-evacuation! sess)))

(def (make-certified-orchestrator-iface)
  (CertifiedOrchestratorIface (make-%certified-orchestrator-adapter)))
