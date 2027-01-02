;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/objects
;;; Feature:   `(http-plane +l0-morphism-gateway)` — Dual-Epoch Fenced `L0`
;;;            Epistemic Morphism TLB Pre-Interceptor for `/v1/chat/completions`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
                 whitebox-l0-dfa-emission?
                 whitebox-l0-dfa-emission-dfa-forced-text
                 whitebox-l0-dfa-emission-motif-tag
                 whitebox-l0-dfa-emission-risk-mnats)
        (only-in :tao3k/kontinuum/runtime/edvm/l0-motif-distiller
                 create-edvm-l0-distiller
                 edvm-l0-distiller-retract-epoch!
                 edvm-l0-distiller-resolve-or-distill!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        :tao3k/kontinuum/server/wire/http-json
        "./types.ss"
        "./func.ss")

(export
  create-l0-morphism-gateway
  default-l0-morphism-gateway
  reset-default-l0-morphism-gateway!
  l0-morphism-gateway-dred-epoch
  l0-morphism-gateway-plasticity-epoch
  l0-morphism-gateway-retract-dred-epoch!
  l0-morphism-gateway-bump-plasticity-epoch!
  l0-morphism-gateway-record-gpu-dispatch!
  l0-morphism-gateway-promote-federated-lemma!
  l0-morphism-gateway-attach-federation-peer!
  l0-morphism-gateway-harvest-federation-peer!
  l0-morphism-gateway-try-resolve!
  try-serve-openai-l0-morphism-gateway!
  l0-morphism-gateway-stats
  L0MorphismGatewayExports
  EnableL0MorphismGateway)

(declare (block) (standard-bindings) (extended-bindings))

(def (create-l0-morphism-gateway
       max-entries:    (cap : :fixnum := 2048)
       tau-cert-mnats: (tau : :fixnum := 105)) => l0-morphism-gateway
  (make-l0-morphism-gateway
    (create-edvm-l0-distiller dred-epoch: 1 max-entries: (fxmax 16 cap))
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 1)
    (make-hash-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-box #f)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (fxmax 16 cap)
    (fxmax 0 tau)))

(def %default-l0-gateway-box (make-atomic-box (create-l0-morphism-gateway)))

(def (default-l0-morphism-gateway) => l0-morphism-gateway
  (:- (atomic-box-ref %default-l0-gateway-box (memory-order acquire)) l0-morphism-gateway))

(def (reset-default-l0-morphism-gateway!) => l0-morphism-gateway
  (let ((g (create-l0-morphism-gateway)))
    (atomic-box-set! %default-l0-gateway-box g (memory-order release))
    g))

(def (l0-morphism-gateway-dred-epoch (gw : l0-morphism-gateway)) => :fixnum
  (:- (atomic-fxbox-ref (l0-morphism-gateway-live-dred-epoch-box gw) (memory-order acquire)) :fixnum))

(def (l0-morphism-gateway-plasticity-epoch (gw : l0-morphism-gateway)) => :fixnum
  (:- (atomic-fxbox-ref (l0-morphism-gateway-live-plasticity-epoch-box gw) (memory-order acquire)) :fixnum))

(def (l0-morphism-gateway-retract-dred-epoch! (gw : l0-morphism-gateway)) => :fixnum
  (edvm-l0-distiller-retract-epoch! (l0-morphism-gateway-distiller gw))
  (fx+ 1 (:- (atomic-fxbox-fetch-add! (l0-morphism-gateway-live-dred-epoch-box gw) 1 (memory-order acquire-release)) :fixnum)))

(def (l0-morphism-gateway-bump-plasticity-epoch! (gw : l0-morphism-gateway)) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! (l0-morphism-gateway-live-plasticity-epoch-box gw) 1 (memory-order acquire-release)) :fixnum)))

(def (l0-morphism-gateway-record-gpu-dispatch! (gw : l0-morphism-gateway)) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! (l0-morphism-gateway-gpu-dispatches-box gw) 1 (memory-order relaxed)) :fixnum)))

(def (%verdict-sym->code (s : :symbol)) => :fixnum
  (cond ((eq? s 'mount-zero-gpu) 1)
        ((eq? s 'tie-reanchor-one-wave) 2)
        ((eq? s 'slash-byzantine) 3)
        (else 0)))

;; Promote a verified `Bucket-1` heterogeneous lemma into the dual-epoch fenced HTTP `L0` TLB
;; strictly gated by Lean 4 Law `XVF-3` (`federated-l0-promotion-admissible?`).
(def (l0-morphism-gateway-promote-federated-lemma!
       (gw : l0-morphism-gateway)
       (verdict-sym : :symbol)
       (prompt-utf8 : :string)
       (lemma-utf8 : :string)
       (claimed-risk-mnats : :fixnum)
       (cart-dred-epoch : :fixnum)
       (cart-plast-epoch : :fixnum)
       provenance: (prov : :symbol := 'bucket1-federated-tier1)) => :boolean
  (let* ((live-dr (l0-morphism-gateway-dred-epoch gw))
         (live-pl (l0-morphism-gateway-plasticity-epoch gw))
         (tau     (l0-morphism-gateway-tau-cert-mnats gw))
         (admit?  (qsm.federated-l0-promotion-admissible?
                    (%verdict-sym->code verdict-sym)
                    (fx> (string-length prompt-utf8) 0)
                    (fx> (string-length lemma-utf8) 0)
                    claimed-risk-mnats tau
                    cart-dred-epoch live-dr
                    cart-plast-epoch live-pl)))
    (if (not admit?)
      (begin
        (atomic-fxbox-fetch-add! (l0-morphism-gateway-fed-rejected-box gw) 1 (memory-order relaxed))
        #f)
      (let ((tbl (l0-morphism-gateway-tlb-entries gw))
            (key (l0-gateway-canonical-key prompt-utf8)))
        (when (fx>= (hash-length tbl) (l0-morphism-gateway-max-entries gw))
          (hash-clear! tbl))
        (hash-put! tbl key (vector live-dr live-pl lemma-utf8 prov 0 claimed-risk-mnats prov))
        (atomic-fxbox-fetch-add! (l0-morphism-gateway-fed-promoted-box gw) 1 (memory-order release))
        #t))))

;; Attach or detach a `(actor-protocol +epistemic-federation)` peer + receiver margin callback
;; (`#f` detaches cleanly; `0` overhead on `/v1/chat/completions` when detached).
(def (l0-morphism-gateway-attach-federation-peer!
       (gw : l0-morphism-gateway) peer (recv-margin-fn #f)) => :void
  (atomic-box-set!
    (l0-morphism-gateway-attached-peer-box gw)
    (if (and (efed.epistemic-federation-peer? peer) (procedure? recv-margin-fn))
      (cons peer recv-margin-fn)
      #f)
    (memory-order release))
  (void))

;; Harvest pending `Bucket-1` frames from an epistemic federation peer and promote ONLY
;; Lean-verified `'mount-zero-gpu` cartridges into this live HTTP `L0` gateway.
;; Returns `(values promoted-count rejected-count verdicts-list)`.
(def (l0-morphism-gateway-harvest-federation-peer!
       (gw : l0-morphism-gateway)
       peer (recv-margin-fn : :procedure)
       budget: (budget : :fixnum := 64))
  (let* ((verdicts (efed.epistemic-federation-harvest-bucket1-frames!
                     peer recv-margin-fn budget: budget))
         (live-pl  (l0-morphism-gateway-plasticity-epoch gw))
         (prom 0) (rej 0))
    (for-each
      (lambda (v)
        (if (not (efed.epistemic-bucket1-rx-verdict? v))
          (set! rej (fx+ rej 1))
          (let* ((vsym (efed.epistemic-bucket1-rx-verdict-verdict v))
                 (tier (efed.epistemic-bucket1-rx-verdict-tier v))
                 (cart (efed.epistemic-bucket1-rx-verdict-cartridge v))
                 (prov (if (eq? tier 'tier-0-ascent) 'bucket1-federated-tier0 'bucket1-federated-tier1)))
            (if (and (efed.epistemic-bucket1-cartridge? cart)
                     (l0-morphism-gateway-promote-federated-lemma!
                       gw vsym
                       (efed.epistemic-bucket1-cartridge-prompt-utf8 cart)
                       (efed.epistemic-bucket1-cartridge-lemma-utf8 cart)
                       (efed.epistemic-bucket1-cartridge-claimed-risk-mnats cart)
                       (efed.epistemic-bucket1-cartridge-epoch-gen cart)
                       live-pl
                       provenance: prov))
              (set! prom (fx+ prom 1))
              (set! rej (fx+ rej 1))))))
      verdicts)
    (values prom rej verdicts)))

;; Resolve request through dual-epoch fenced `L0` Morphism TLB before waking GPU.
;; Returns `(values hit? answer-text motif-kind cache-hit? latency-ns)`.
(def (l0-morphism-gateway-try-resolve!
       (gw : l0-morphism-gateway) obj
       contaminated?:       (contaminated? : :boolean := #f)
       allow-fresh-distill?: (allow-distill? : :boolean := #t))
  (let ((attached (atomic-box-ref (l0-morphism-gateway-attached-peer-box gw) (memory-order acquire))))
    (when (pair? attached)
      (l0-morphism-gateway-harvest-federation-peer! gw (car attached) (cdr attached) budget: 16)))
  (let ((prompt (l0-gateway-extract-prompt-text obj)))
    (if (fx= (string-length prompt) 0)
      (values #f #f #f #f 0)
      (let-values (((det? nsb? not-contam?) (l0-gateway-request-flags obj contaminated?)))
        (if (not (and det? nsb? not-contam?))
          (values #f #f #f #f 0)
          (let* ((t0       (host-clock-now-s))
                 (live-dr  (l0-morphism-gateway-dred-epoch gw))
                 (live-pl  (l0-morphism-gateway-plasticity-epoch gw))
                 (tau      (l0-morphism-gateway-tau-cert-mnats gw))
                 (tbl      (l0-morphism-gateway-tlb-entries gw))
                 (key      (l0-gateway-canonical-key prompt))
                 (ent      (hash-ref tbl key #f)))
            (cond
              ((vector? ent)
               (let ((edr  (:- (vector-ref ent 0) :fixnum))
                     (epl  (:- (vector-ref ent 1) :fixnum))
                     (ans  (:- (vector-ref ent 2) :string))
                     (mk   (vector-ref ent 3))
                     (res  (:- (vector-ref ent 4) :fixnum))
                     (risk (:- (vector-ref ent 5) :fixnum))
                     (prov (if (fx>= (vector-length ent) 7) (vector-ref ent 6) 'local-symbolic-distiller)))
                 (if (qsm.l0-serving-short-circuit-admissible?
                       det? nsb? not-contam? edr live-dr epl live-pl res risk tau)
                   (let ((ns (fxmax 1 (inexact->exact (flround (fl* 1.0e9 (fl- (host-clock-now-s) t0)))))))
                     (atomic-fxbox-fetch-add! (l0-morphism-gateway-hits-box gw) 1 (memory-order relaxed))
                     (atomic-fxbox-fetch-add! (l0-morphism-gateway-cache-hits-box gw) 1 (memory-order relaxed))
                     (unless (eq? prov 'local-symbolic-distiller)
                       (atomic-fxbox-fetch-add! (l0-morphism-gateway-fed-hits-box gw) 1 (memory-order relaxed)))
                     (atomic-fxbox-set! (l0-morphism-gateway-last-hit-ns-box gw) ns (memory-order release))
                     (values #t ans mk #t ns))
                   ;; Dual-epoch fence tripped (DRed or SI-Plasticity bumped): evict stale entry & fail closed!
                   (begin
                     (hash-remove! tbl key)
                     (atomic-fxbox-fetch-add! (l0-morphism-gateway-epoch-fenced-box gw) 1 (memory-order relaxed))
                     (values #f #f #f #f 0)))))
              (allow-distill?
               (let-values (((em _cached?)
                             (edvm-l0-distiller-resolve-or-distill!
                               (l0-morphism-gateway-distiller gw) prompt)))
                 (if (and (whitebox-l0-dfa-emission? em)
                          (qsm.l0-serving-short-circuit-admissible?
                            det? nsb? not-contam?
                            live-dr live-dr live-pl live-pl
                            0 (whitebox-l0-dfa-emission-risk-mnats em) tau))
                   (let* ((ans (whitebox-l0-dfa-emission-dfa-forced-text em))
                          (mk  (whitebox-l0-dfa-emission-motif-tag em))
                          (rk  (whitebox-l0-dfa-emission-risk-mnats em))
                          (ns  (fxmax 1 (inexact->exact (flround (fl* 1.0e9 (fl- (host-clock-now-s) t0)))))))
                     (when (fx>= (hash-length tbl) (l0-morphism-gateway-max-entries gw))
                       (hash-clear! tbl))
                     (hash-put! tbl key (vector live-dr live-pl ans mk 0 rk 'local-symbolic-distiller))
                     (atomic-fxbox-fetch-add! (l0-morphism-gateway-hits-box gw) 1 (memory-order relaxed))
                     (atomic-fxbox-fetch-add! (l0-morphism-gateway-fresh-distills-box gw) 1 (memory-order relaxed))
                     (atomic-fxbox-set! (l0-morphism-gateway-last-hit-ns-box gw) ns (memory-order release))
                     (values #t ans mk #f ns))
                   (values #f #f #f #f 0))))
              (else (values #f #f #f #f 0)))))))))

(def (try-serve-openai-l0-morphism-gateway!
       resp obj (is-chat? : :boolean) (stream? : :boolean)
       (req-id : :string) (model-name : :string)
       gateway:       (gw-opt #f)
       contaminated?: (contaminated? : :boolean := #f)) => :boolean
  (let ((gw (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway))))
    (let-values (((hit? ans mk cache-hit? ns)
                  (l0-morphism-gateway-try-resolve! gw obj contaminated?: contaminated?)))
      (if (not hit?)
        #f
        (let ((dr   (l0-morphism-gateway-dred-epoch gw))
              (pl   (l0-morphism-gateway-plasticity-epoch gw))
              (prov (if (or (eq? mk 'bucket1-federated-tier0) (eq? mk 'bucket1-federated-tier1))
                      mk 'local-symbolic-distiller)))
          (if stream?
            (let ((writer (begin-sse-stream! resp)))
              (write-sse-chunk! writer req-id ans model-name 0 is-chat?)
              (write-sse-meta-chunk!
                writer req-id 'stop
                (hash ("epistemic_short_circuit" #t)
                      ("tier" "l0-morphism-tlb")
                      ("provenance" (symbol->string prov))
                      ("cache_hit" cache-hit?)
                      ("gpu_wave_dispatches" 0)
                      ("dred_epoch" dr)
                      ("plasticity_epoch" pl)
                      ("latency_ns" ns))
                model-name #f 0 is-chat?)
              (write-sse-done! writer))
            (write-json-response!
              resp OK
              (l0-gateway-build-openai-payload
                req-id model-name is-chat? ans mk cache-hit? dr pl ns provenance: prov)))
          #t)))))

(def (l0-morphism-gateway-stats (gw : l0-morphism-gateway)) => :list
  (list (cons 'dred-epoch (l0-morphism-gateway-dred-epoch gw))
        (cons 'plasticity-epoch (l0-morphism-gateway-plasticity-epoch gw))
        (cons 'l0-hits (atomic-fxbox-ref (l0-morphism-gateway-hits-box gw) (memory-order acquire)))
        (cons 'l0-cache-hits (atomic-fxbox-ref (l0-morphism-gateway-cache-hits-box gw) (memory-order acquire)))
        (cons 'l0-fresh-distills (atomic-fxbox-ref (l0-morphism-gateway-fresh-distills-box gw) (memory-order acquire)))
        (cons 'gpu-wave-dispatches (atomic-fxbox-ref (l0-morphism-gateway-gpu-dispatches-box gw) (memory-order acquire)))
        (cons 'epoch-fenced (atomic-fxbox-ref (l0-morphism-gateway-epoch-fenced-box gw) (memory-order acquire)))
        (cons 'federated-promoted (atomic-fxbox-ref (l0-morphism-gateway-fed-promoted-box gw) (memory-order acquire)))
        (cons 'federated-rejected (atomic-fxbox-ref (l0-morphism-gateway-fed-rejected-box gw) (memory-order acquire)))
        (cons 'federated-hits (atomic-fxbox-ref (l0-morphism-gateway-fed-hits-box gw) (memory-order acquire)))
        (cons 'last-hit-ns (atomic-fxbox-ref (l0-morphism-gateway-last-hit-ns-box gw) (memory-order acquire)))
        (cons 'tlb-entries (hash-length (l0-morphism-gateway-tlb-entries gw)))))

(def L0MorphismGatewayExports
  (.o (proto := L0MorphismGatewayProto.)
      (create := create-l0-morphism-gateway)
      (default := default-l0-morphism-gateway)
      (reset-default! := reset-default-l0-morphism-gateway!)
      (retract-dred-epoch! := l0-morphism-gateway-retract-dred-epoch!)
      (bump-plasticity-epoch! := l0-morphism-gateway-bump-plasticity-epoch!)
      (record-gpu-dispatch! := l0-morphism-gateway-record-gpu-dispatch!)
      (promote-federated-lemma! := l0-morphism-gateway-promote-federated-lemma!)
      (attach-federation-peer! := l0-morphism-gateway-attach-federation-peer!)
      (harvest-federation-peer! := l0-morphism-gateway-harvest-federation-peer!)
      (try-resolve! := l0-morphism-gateway-try-resolve!)
      (try-serve-openai! := try-serve-openai-l0-morphism-gateway!)
      (stats := l0-morphism-gateway-stats)))

(def (EnableL0MorphismGateway base)
  (.o (:: self base)
      (l0-morphism-gateway := L0MorphismGatewayExports)))
