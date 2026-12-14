;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   CausalIrServingState
;;;
;;; Native Gerbil `:std/sync/atomic` & `:std/sync/mutex-guard` runtime registry,
;;; bounded FIFO eviction, exact-once three-state CAS lifecycle
;;; (`Active -> Closing -> Closed`), exact-once GDN/prefix-cache slot release,
;;; monotonic reset generations, and wait-free telemetry counters.
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO raw `mutex-lock!` calls.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/server/http-plane/features/causal-operator/types
        :tao3k/kontinuum/server/http-plane/features/causal-operator/objects)

(export
  +cir-default-safety-floor+
  +cir-default-max-runtimes+
  +cir-lifecycle-active+
  +cir-lifecycle-closing+
  +cir-lifecycle-closed+
  ;; Portable device prefix cache primary API (`REQ-DELC-65`)
  cir-device-cache
  cir-device-cache?
  make-cir-device-cache
  cir-device-cache-root-slot
  cir-device-cache-root-slot-set!
  cir-device-cache-root-toks
  cir-device-cache-root-toks-set!
  cir-device-cache-root-hits
  cir-device-cache-root-saved
  cir-device-cache-record-root-hit!
  cir-device-cache-residual-pcache
  cir-device-cache-star-root-pool
  cir-device-cache-owner-sess
  cir-device-cache-lifecycle
  cir-device-cache-active?
  cir-device-cache-release-once!
  causal-ir-device-cache-for-runtime
  ;; Legacy compatibility aliases
  cir-metal-cache
  cir-metal-cache?
  make-cir-metal-cache
  cir-metal-cache-root-slot
  cir-metal-cache-root-slot-set!
  cir-metal-cache-root-toks
  cir-metal-cache-root-toks-set!
  cir-metal-cache-root-hits
  cir-metal-cache-root-saved
  cir-metal-cache-record-root-hit!
  cir-metal-cache-residual-pcache
  cir-metal-cache-star-root-pool
  cir-metal-cache-owner-sess
  cir-metal-cache-lifecycle
  cir-metal-cache-active?
  cir-metal-cache-release-once!
  causal-ir-registry-set-capacity!
  causal-ir-registry-capacity
  causal-ir-registry-size
  causal-ir-runtime-generation
  causal-ir-runtime-lifecycle
  causal-ir-world-for-runtime
  causal-ir-reset-world-for-runtime!
  causal-ir-metal-cache-for-runtime
  causal-ir-shutdown-runtime!
  causal-ir-record-request-served!
  causal-ir-record-gpu-invocation!
  causal-ir-record-lifter-short-circuit!
  causal-ir-record-resource-spoofs!
  causal-ir-record-payload-reject!
  causal-ir-bridge-telemetry-snapshot)

(declare (block) (standard-bindings) (extended-bindings))

(def +cir-default-safety-floor+ '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze))
(def +cir-default-max-runtimes+ 64)

;; Three-state atomic lifecycle codes.
(def +cir-lifecycle-active+  0)
(def +cir-lifecycle-closing+ 1)
(def +cir-lifecycle-closed+  2)

(def (%fxbox-cas? ab (expected : :fixnum) (desired : :fixnum)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap! ab expected desired 'acquire-release) expected))

;; Per-runtime portable device prefix cache enforcing GDN + Full-Attention KV
;; prefix coherency with exact-once atomic lifecycle and wait-free hit counters.
(defstruct cir-device-cache
  (root-slot root-toks root-hits-box root-saved-box
   residual-pcache star-root-pool lifecycle-box slot-released-box owner-sess)
  final: #t)

(def (cir-device-cache-root-hits (mc : cir-device-cache)) => :fixnum
  (atomic-fxbox-ref (cir-device-cache-root-hits-box mc) 'acquire))

(def (cir-device-cache-root-saved (mc : cir-device-cache)) => :fixnum
  (atomic-fxbox-ref (cir-device-cache-root-saved-box mc) 'acquire))

(def (cir-device-cache-record-root-hit! (mc : cir-device-cache) (saved : :fixnum))
  (when (fx> saved 0)
    (atomic-fxbox-fetch-add! (cir-device-cache-root-hits-box mc) 1 'relaxed)
    (atomic-fxbox-fetch-add! (cir-device-cache-root-saved-box mc) saved 'relaxed))
  (void))

(def (cir-device-cache-lifecycle (mc : cir-device-cache)) => :fixnum
  (atomic-fxbox-ref (cir-device-cache-lifecycle-box mc) 'acquire))

(def (cir-device-cache-active? (mc : cir-device-cache)) => :boolean
  (fx= (cir-device-cache-lifecycle mc) +cir-lifecycle-active+))

(def (%make-fresh-device-cache sess)
  (make-cir-device-cache
    -1 '()
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (and sess (decision-head-prefix-cache-new sess))
    (create-star-root-prefix-pool)
    (make-atomic-fxbox +cir-lifecycle-active+)
    (make-atomic-fxbox 0)
    sess))

(defalias cir-metal-cache cir-device-cache)
(def cir-metal-cache? cir-device-cache?)
(def make-cir-metal-cache make-cir-device-cache)
(def cir-metal-cache-root-slot cir-device-cache-root-slot)
(def cir-metal-cache-root-slot-set! cir-device-cache-root-slot-set!)
(def cir-metal-cache-root-toks cir-device-cache-root-toks)
(def cir-metal-cache-root-toks-set! cir-device-cache-root-toks-set!)
(def cir-metal-cache-root-hits cir-device-cache-root-hits)
(def cir-metal-cache-root-saved cir-device-cache-root-saved)
(def cir-metal-cache-record-root-hit! cir-device-cache-record-root-hit!)
(def cir-metal-cache-residual-pcache cir-device-cache-residual-pcache)
(def cir-metal-cache-star-root-pool cir-device-cache-star-root-pool)
(def cir-metal-cache-owner-sess cir-device-cache-owner-sess)
(def cir-metal-cache-lifecycle cir-device-cache-lifecycle)
(def cir-metal-cache-active? cir-device-cache-active?)
(def (%make-fresh-metal-cache sess) (%make-fresh-device-cache sess))

;; Per-runtime registry entry bundling world, Metal cache, generation, and lifecycle.
(defstruct cir-runtime-entry
  (world metal-cache generation-box lifecycle-box)
  final: #t)

(defstruct %cir-fifo-q (front back) final: #t)

;; Global completion-FIFO-gated registry + bounded Okasaki FIFO eviction queue.
(def %cir-registry-mu   (make-completion-fifo-gate 'kont-cir-registry))
(def %cir-entries       (make-hash-table-eq))
(def %cir-last-gen      (make-hash-table-eq))
(def %cir-fifo-box      (make-atomic-box (make-%cir-fifo-q '() '())))
(def %cir-max-cap-box   (make-atomic-fxbox +cir-default-max-runtimes+))

;; Wait-free global telemetry counters (`:std/sync/atomic`).
(def %cir-requests-served-box       (make-atomic-fxbox 0))
(def %cir-gpu-invocations-box       (make-atomic-fxbox 0))
(def %cir-lifter-short-circuits-box (make-atomic-fxbox 0))
(def %cir-resource-spoofs-box       (make-atomic-fxbox 0))
(def %cir-payload-rejects-box       (make-atomic-fxbox 0))
(def %cir-registry-evictions-box    (make-atomic-fxbox 0))
(def %cir-shutdown-cleanups-box     (make-atomic-fxbox 0))

(def (causal-ir-record-request-served!)
  (atomic-fxbox-fetch-add! %cir-requests-served-box 1 'relaxed)
  (void))

(def (causal-ir-record-gpu-invocation!)
  (atomic-fxbox-fetch-add! %cir-gpu-invocations-box 1 'relaxed)
  (void))

(def (causal-ir-record-lifter-short-circuit!)
  (atomic-fxbox-fetch-add! %cir-lifter-short-circuits-box 1 'relaxed)
  (void))

(def (causal-ir-record-resource-spoofs! (n : :fixnum))
  (when (fx> n 0)
    (atomic-fxbox-fetch-add! %cir-resource-spoofs-box n 'relaxed))
  (void))

(def (causal-ir-record-payload-reject!)
  (atomic-fxbox-fetch-add! %cir-payload-rejects-box 1 'relaxed)
  (void))

(def (causal-ir-registry-capacity) => :fixnum
  (atomic-fxbox-ref %cir-max-cap-box 'acquire))

(def (causal-ir-registry-set-capacity! (cap : :fixnum))
  (when (fx>= cap 1)
    (atomic-fxbox-set! %cir-max-cap-box cap 'release))
  (causal-ir-registry-capacity))

(def (causal-ir-registry-size)
  (with-completion-fifo-gate %cir-registry-mu
    (hash-length %cir-entries)))

(def (%fifo-push-locked! rt)
  (let ((q (:- (atomic-box-ref %cir-fifo-box (memory-order acquire)) %cir-fifo-q)))
    (atomic-box-set! %cir-fifo-box
      (make-%cir-fifo-q (%cir-fifo-q-front q) (cons rt (%cir-fifo-q-back q)))
      (memory-order release))))

(def (%fifo-pop-live-locked! skip-rt)
  (let* ((q0 (:- (atomic-box-ref %cir-fifo-box (memory-order acquire)) %cir-fifo-q))
         (f0 (%cir-fifo-q-front q0))
         (b0 (%cir-fifo-q-back q0))
         (max-steps (fx+ (length f0) (length b0))))
    (let lp ((rem max-steps) (front f0) (back b0))
      (if (fx<= rem 0)
        (begin
          (atomic-box-set! %cir-fifo-box (make-%cir-fifo-q front back) (memory-order release))
          #f)
        (let-values (((f b) (if (and (null? front) (pair? back))
                              (values (reverse back) '())
                              (values front back))))
          (if (null? f)
            (begin
              (atomic-box-set! %cir-fifo-box (make-%cir-fifo-q '() '()) (memory-order release))
              #f)
            (let ((cand (car f))
                  (rest (cdr f)))
              (cond
                ((eq? cand skip-rt)
                 (let ((nb (cons cand b)))
                   (if (or (fx<= rem 1) (and (null? rest) (null? b)))
                     (begin
                       (atomic-box-set! %cir-fifo-box (make-%cir-fifo-q rest nb) (memory-order release))
                       #f)
                     (lp (fx- rem 1) rest nb))))
                ((hash-key? %cir-entries cand)
                 (atomic-box-set! %cir-fifo-box (make-%cir-fifo-q rest b) (memory-order release))
                 cand)
                (else
                 (lp (fx- rem 1) rest b))))))))))

;; Exact-once release of a `cir-device-cache`'s residual prefix cache and GDN root slot.
;; Fault-isolated via `with-catch`; returns `#t` strictly for the sole CAS winner.
(def (cir-device-cache-release-once! (mc : cir-device-cache) (sess #f) (on-release-hook #f)) => :boolean
  (let ((won-lifecycle? (%fxbox-cas? (cir-device-cache-lifecycle-box mc)
                                     +cir-lifecycle-active+
                                     +cir-lifecycle-closing+)))
    (if (not (%fxbox-cas? (cir-device-cache-slot-released-box mc) 0 1))
      #f
      (unwind-protect
        (begin
          (when (decision-head-prefix-cache? (cir-device-cache-residual-pcache mc))
            (with-catch void
              (lambda () (decision-head-prefix-cache-release! (cir-device-cache-residual-pcache mc)))))
          (let ((sid (cir-device-cache-root-slot mc))
                (eff-sess (or sess (cir-device-cache-owner-sess mc))))
            (set! (cir-device-cache-root-slot mc) -1)
            (set! (cir-device-cache-root-toks mc) '())
            (when (and eff-sess (fx>= sid 0))
              (with-catch void
                (lambda ()
                  (let ((pool (model-session-gdn-pool eff-sess)))
                    (gdn-pool-release-slot! pool sid)))))
            (when (star-root-prefix-pool? (cir-device-cache-star-root-pool mc))
              (with-catch void
                (lambda ()
                  (star-root-pool-release-all!
                    (cir-device-cache-star-root-pool mc)
                    (and eff-sess (model-session-gdn-pool eff-sess)))))))
          (when (procedure? on-release-hook)
            (with-catch void (lambda () (on-release-hook mc))))
          (atomic-fxbox-fetch-add! %cir-shutdown-cleanups-box 1 'relaxed)
          #t)
        (begin
          (when won-lifecycle?
            (atomic-fxbox-set! (cir-device-cache-lifecycle-box mc) +cir-lifecycle-closed+ 'release))
          (when (fx= (cir-device-cache-lifecycle mc) +cir-lifecycle-active+)
            (atomic-fxbox-set! (cir-device-cache-lifecycle-box mc) +cir-lifecycle-closed+ 'release)))))))

(def cir-metal-cache-release-once! cir-device-cache-release-once!)

(def (%evict-overflow-locked! skip-rt)
  (let ((cap (causal-ir-registry-capacity))
        (evicted '()))
    (let lp ()
      (when (fx>= (hash-length %cir-entries) cap)
        (let ((old-rt (%fifo-pop-live-locked! skip-rt)))
          (when old-rt
            (let ((old-entry (hash-get %cir-entries old-rt)))
              (hash-remove! %cir-entries old-rt)
              (when (cir-runtime-entry? old-entry)
                (%fxbox-cas? (cir-runtime-entry-lifecycle-box old-entry)
                             +cir-lifecycle-active+ +cir-lifecycle-closing+)
                (atomic-fxbox-fetch-add! %cir-registry-evictions-box 1 'relaxed)
                (set! evicted (cons old-entry evicted))))
            (lp)))))
    evicted))

(def (%finalize-evicted! evicted)
  (for-each
    (lambda (entry)
      (when (cir-runtime-entry? entry)
        (let ((mc (cir-runtime-entry-metal-cache entry)))
          (when (cir-metal-cache? mc)
            (cir-metal-cache-release-once! mc (cir-metal-cache-owner-sess mc))))
        (atomic-fxbox-set! (cir-runtime-entry-lifecycle-box entry) +cir-lifecycle-closed+ 'release)))
    evicted))

(def (%next-generation-locked! rt) => :fixnum
  (let* ((prev (hash-ref %cir-last-gen rt 0))
         (nxt  (fx+ prev 1)))
    (hash-put! %cir-last-gen rt nxt)
    nxt))

(def (causal-ir-runtime-generation rt)
  (with-completion-fifo-gate %cir-registry-mu
    (let ((entry (hash-get %cir-entries rt)))
      (if (cir-runtime-entry? entry)
        (atomic-fxbox-ref (cir-runtime-entry-generation-box entry) 'acquire)
        (hash-ref %cir-last-gen rt 0)))))

(def (causal-ir-runtime-lifecycle rt)
  (with-completion-fifo-gate %cir-registry-mu
    (let ((entry (hash-get %cir-entries rt)))
      (if (cir-runtime-entry? entry)
        (atomic-fxbox-ref (cir-runtime-entry-lifecycle-box entry) 'acquire)
        +cir-lifecycle-closed+))))

(def (causal-ir-world-for-runtime rt)
  (let-values (((w evicted)
                (with-completion-fifo-gate %cir-registry-mu
                  (let ((entry (hash-get %cir-entries rt)))
                    (if (and (cir-runtime-entry? entry)
                             (causal-world? (cir-runtime-entry-world entry)))
                      (values (cir-runtime-entry-world entry) '())
                      (let* ((ev   (%evict-overflow-locked! rt))
                             (nw   (create-causal-world +cir-default-safety-floor+))
                             (gen  (%next-generation-locked! rt))
                             (nent (make-cir-runtime-entry
                                     nw #f
                                     (make-atomic-fxbox gen)
                                     (make-atomic-fxbox +cir-lifecycle-active+))))
                        (hash-put! %cir-entries rt nent)
                        (%fifo-push-locked! rt)
                        (values nw ev)))))))
    (%finalize-evicted! evicted)
    w))

(def (causal-ir-reset-world-for-runtime! rt (safety-floor : :list := +cir-default-safety-floor+))
  (let-values (((nw evicted)
                (with-completion-fifo-gate %cir-registry-mu
                  (let* ((existing (hash-get %cir-entries rt))
                         (ev (if (cir-runtime-entry? existing)
                               '()
                               (%evict-overflow-locked! rt)))
                         (nw  (create-causal-world safety-floor))
                         (gen (%next-generation-locked! rt)))
                    (if (cir-runtime-entry? existing)
                      (begin
                        (set! (cir-runtime-entry-world existing) nw)
                        (atomic-fxbox-set! (cir-runtime-entry-generation-box existing) gen 'release)
                        (atomic-fxbox-set! (cir-runtime-entry-lifecycle-box existing) +cir-lifecycle-active+ 'release))
                      (let ((nent (make-cir-runtime-entry
                                    nw #f
                                    (make-atomic-fxbox gen)
                                    (make-atomic-fxbox +cir-lifecycle-active+))))
                        (hash-put! %cir-entries rt nent)
                        (%fifo-push-locked! rt)))
                    (values nw ev)))))
    (%finalize-evicted! evicted)
    nw))

(def (causal-ir-device-cache-for-runtime rt sess)
  (let-values (((mc evicted replaced-mc)
                (with-completion-fifo-gate %cir-registry-mu
                  (let ((entry (hash-get %cir-entries rt)))
                    (if (cir-runtime-entry? entry)
                      (let* ((cur (cir-runtime-entry-metal-cache entry))
                             (sess-match?
                               (and (cir-device-cache? cur)
                                    (cir-device-cache-active? cur)
                                    (or (not sess)
                                        (eq? (cir-device-cache-owner-sess cur) sess)))))
                        (if sess-match?
                          (values cur '() #f)
                          (let ((nmc (%make-fresh-device-cache sess)))
                            (set! (cir-runtime-entry-metal-cache entry) nmc)
                            (values nmc '() (and (cir-device-cache? cur) cur)))))
                      (let* ((ev   (%evict-overflow-locked! rt))
                             (nw   (create-causal-world +cir-default-safety-floor+))
                             (nmc  (%make-fresh-device-cache sess))
                             (gen  (%next-generation-locked! rt))
                             (nent (make-cir-runtime-entry
                                     nw nmc
                                     (make-atomic-fxbox gen)
                                     (make-atomic-fxbox +cir-lifecycle-active+))))
                        (hash-put! %cir-entries rt nent)
                        (%fifo-push-locked! rt)
                        (values nmc ev #f)))))))
    (when (cir-device-cache? replaced-mc)
      (cir-device-cache-release-once! replaced-mc (cir-device-cache-owner-sess replaced-mc)))
    (%finalize-evicted! evicted)
    mc))

(def causal-ir-metal-cache-for-runtime causal-ir-device-cache-for-runtime)

;; Exact-once, unwind-safe shutdown of a runtime's Causal IR world and Metal cache.
(def (causal-ir-shutdown-runtime! rt (sess #f) (on-release-hook #f))
  (let ((entry (with-completion-fifo-gate %cir-registry-mu
                 (let ((ent (hash-get %cir-entries rt)))
                   (when (cir-runtime-entry? ent)
                     (hash-remove! %cir-entries rt)
                     (%fxbox-cas? (cir-runtime-entry-lifecycle-box ent)
                                  +cir-lifecycle-active+
                                  +cir-lifecycle-closing+))
                   ent))))
    (when (cir-runtime-entry? entry)
      (unwind-protect
        (let ((mc (cir-runtime-entry-metal-cache entry)))
          (when (cir-metal-cache? mc)
            (cir-metal-cache-release-once! mc sess on-release-hook)))
        (atomic-fxbox-set! (cir-runtime-entry-lifecycle-box entry) +cir-lifecycle-closed+ 'release)))
    (void)))

(def (causal-ir-bridge-telemetry-snapshot)
  `((requests-served       . ,(atomic-fxbox-ref %cir-requests-served-box 'acquire))
    (gpu-invocations       . ,(atomic-fxbox-ref %cir-gpu-invocations-box 'acquire))
    (lifter-short-circuits . ,(atomic-fxbox-ref %cir-lifter-short-circuits-box 'acquire))
    (resource-spoofs       . ,(atomic-fxbox-ref %cir-resource-spoofs-box 'acquire))
    (payload-rejects       . ,(atomic-fxbox-ref %cir-payload-rejects-box 'acquire))
    (registry-evictions    . ,(atomic-fxbox-ref %cir-registry-evictions-box 'acquire))
    (shutdown-cleanups     . ,(atomic-fxbox-ref %cir-shutdown-cleanups-box 'acquire))
    (registry-size         . ,(causal-ir-registry-size))
    (registry-capacity     . ,(causal-ir-registry-capacity))))
