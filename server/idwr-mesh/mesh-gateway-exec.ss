;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature: MeshGatewayExec
;;;
;;; Profile-driven multi-model serving gateway lifecycle (`open-mesh-gateway-from-profiles!`,
;;; backwards-compatible `open-mesh-gateway!`, `close-mesh-gateway!`,
;;; `mesh-gateway-telemetry-alist`, dynamic `mesh-gateway-select-slot`) and off-lock SSE
;;; inference execution (`mesh-gateway-execute-inference!`) with reverse-order partial-init
;;; unwind and native `:std/sync/mutex-guard` GPU critical section.
;;; Pure-Scheme, ZERO raw mutex locking, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export open-mesh-gateway-from-profiles!
        open-mesh-gateway-from-dynamic-config!
        open-mesh-gateway!
        close-mesh-gateway!
        mesh-gateway-telemetry-alist
        mesh-gateway-select-slot
        mesh-gateway-apply-stability-and-stream!
        mesh-gateway-execute-inference!
        mesh-gateway-exec-fault-count reset-mesh-gateway-exec-fault-count!)

(import (only-in :clan/poo/object .o .@ .has?)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/config/dynamic-config
                 dynamic-config-runtime?)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/idwr-mesh/depth-width-wavefront
        :tao3k/kontinuum/server/idwr-mesh/scheme-model-bundle
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/server/idwr-mesh/cegar-microslice-cbf
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/controller
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/feedback
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-escape
        :tao3k/kontinuum/server/idwr-mesh/mesh-wormhole-attractor
        :tao3k/kontinuum/server/idwr-mesh/mesh-predictive-stress
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/universal-spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/cross-model-emmu-transfer
        :tao3k/kontinuum/server/idwr-mesh/spectral-cluster-router
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank
        :tao3k/kontinuum/server/idwr-mesh/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/idwr-mesh/plas-serving-router
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-codec
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-state
        (only-in :tao3k/kontinuum/runtime/dynamical-stability/types
                 make-stability-step-evidence
                 stability-wave-receipt-regime
                 stability-wave-receipt-closure-trailer)
        (only-in :tao3k/kontinuum/runtime/dynamical-stability/features/speculative-loop-veto/objects
                 detect-periodic-token-tail?)
        (only-in :tao3k/kontinuum/runtime/dynamical-stability/features/wavefront-bridge/objects
                 stability-wavefront-bridge?
                 stability-bridge-step-wave!
                 stability-bridge-commit-partial-wave!
                 stability-bridge-advance-egress!
                 stability-bridge-stats)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-take!))

(def *mesh-gateway-exec-fault-count* (make-atomic-fxbox 0))
(def (mesh-gateway-exec-fault-count) (atomic-fxbox-ref *mesh-gateway-exec-fault-count* (memory-order acquire)))
(def (reset-mesh-gateway-exec-fault-count!) (atomic-fxbox-set! *mesh-gateway-exec-fault-count* 0 (memory-order release)) (void))
(def (%mesh-gateway-exec-record-fault-false! _e) (atomic-fxbox-fetch-add! *mesh-gateway-exec-fault-count* 1 (memory-order relaxed)) #f)

(declare (block) (standard-bindings) (extended-bindings))

(def (%req-key a k)
  (let ((p (assoc k a)))
    (if p (cdr p) (error "mesh-gateway missing key" k))))

(def (%find-slot-by-family-hint pairs hint)
  (let lp ((ps pairs))
    (cond
     ((null? ps) #f)
     ((or (http-str-find-sub (string-downcase (mesh-gateway-model-spec-family (caar ps))) hint 0)
          (http-str-find-sub (string-downcase (mesh-gateway-model-spec-id (caar ps))) hint 0))
      (cdar ps))
     (else (lp (cdr ps))))))

(def (%materialize-gateway-slots! gw)
  (for-each (lambda (_v) (void))
    (list (.@ gw engine-id) (.@ gw role) (.@ gw port) (.@ gw wave) (.@ gw k-max)
          (.@ gw ctrl) (.@ gw model-slots) (.@ gw emmu-cache) (.@ gw emmu-feedback)
          (.@ gw emmu-escape) (.@ gw wormhole) (.@ gw predictive) (.@ gw universal-basis)
          (.@ gw cross-transfer) (.@ gw cluster-router) (.@ gw paged-bank)
          (.@ gw plas-state) (.@ gw lifecycle) (.@ gw qwen-slot) (.@ gw gemma-slot)
          (.@ gw gpu-mutex) (.@ gw server-box) (.@ gw thread-box)
          (.@ gw running-box)))
  gw)

;; Primary Profile-driven gateway constructor: accepts ANY non-empty list of
;; `mesh-gateway-model-spec` descriptors resolved from `profiles/inference`.
(def (open-mesh-gateway-from-profiles!
       model-specs
       port: (p-port 19472) wave: (p-wave 32) k-max: (p-k-max 4)
       pack-path: (p-pack (runtime-scratch-path "idwr_emmu_cache.kpack"))
       fresh-pack?: (p-fresh-pack? #t)
       lock-pack?: (p-lock-pack? #t)
       max-active-conns: (p-max-conns +mesh-gateway-default-max-conns+))
  (unless (and (pair? model-specs) (andmap mesh-gateway-model-spec? model-specs))
    (error "open-mesh-gateway-from-profiles!: requires non-empty list of mesh-gateway-model-spec"))
  (let ((unwind-stack '()))
    (def (push-unwind! thunk) (set! unwind-stack (cons thunk unwind-stack)))
    (with-exception-catcher
      (lambda (e)
        (mesh-gateway-unwind-resources! unwind-stack)
        (raise e))
      (lambda ()
        (let ((lock-fd (if p-lock-pack?
                         (let ((fd (packstore-writer-lock-acquire! p-pack)))
                           (unless fd
                             (error "mesh-gateway: packstore writer lock busy" 'packstore_lock_busy p-pack))
                           (push-unwind! (lambda () (c-kont-idwr-pack-lock-release fd)))
                           fd)
                         -1)))
          (let* ((first-gguf (mesh-gateway-model-spec-gguf-path (car (reverse model-specs))))
                 (ec  (open-mesh-emmu-cache! p-pack fresh?: p-fresh-pack?))
                 (_   (push-unwind! (lambda () (close-mesh-emmu-cache! ec))))
                 (fb  (open-mesh-emmu-feedback!))
                 (_   (push-unwind! (lambda () (close-mesh-emmu-feedback! fb))))
                 (esc (open-mesh-emmu-escape! first-gguf))
                 (_   (push-unwind! (lambda () (close-mesh-emmu-escape! esc))))
                 (wh  (open-unified-8d-wormhole!))
                 (pd  (open-unified-8d-predictive!))
                 (ub  (open-universal-spectral-basis!))
                 (_   (push-unwind! (lambda () (close-universal-spectral-basis! ub))))
                 (cm  (open-cross-model-emmu-transfer!))
                 (_   (push-unwind! (lambda () (close-cross-model-emmu-transfer! cm))))
                 (cr  (open-spectral-cluster-router!))
                 (_   (push-unwind! (lambda () (close-spectral-cluster-router! cr))))
                 (pb  (open-paged-multiturn-bank!))
                 (_   (push-unwind! (lambda () (close-paged-multiturn-bank! pb))))
                 (ps  (open-plas-serving-state!))
                 (_   (push-unwind! (lambda () (close-plas-serving-state! ps))))
                 (lc  (make-gateway-lifecycle-state p-pack lock-fd))
                 ;; Open every Profile-configured model bundle dynamically.
                 (slot-pairs
                   (let lp ((specs model-specs) (acc '()))
                     (if (null? specs)
                       (reverse acc)
                       (let* ((sp (car specs))
                              (b  (open-scheme-model-bundle!
                                    (mesh-gateway-model-spec-id sp)
                                    (mesh-gateway-model-spec-label sp)
                                    (mesh-gateway-model-spec-gguf-path sp)
                                    (mesh-gateway-model-spec-kidx-path sp)
                                    (mesh-gateway-model-spec-size-gb sp)
                                    (mesh-gateway-model-spec-layers sp)
                                    (mesh-gateway-model-spec-early-layer sp)
                                    (mesh-gateway-model-spec-wave sp)
                                    (mesh-gateway-model-spec-k-max sp)))
                              ;; Refresh spec with runtime-inspected vocab/hidden-dim from GGUF bundle.
                              (sp-live (make-mesh-gateway-model-spec
                                         (mesh-gateway-model-spec-id sp)
                                         (mesh-gateway-model-spec-label sp)
                                         (mesh-gateway-model-spec-profile-id sp)
                                         (mesh-gateway-model-spec-family sp)
                                         (mesh-gateway-model-spec-gguf-path sp)
                                         (mesh-gateway-model-spec-kidx-path sp)
                                         (mesh-gateway-model-spec-size-gb sp)
                                         (.@ b layers)
                                         (mesh-gateway-model-spec-early-layer sp)
                                         (.@ b vocab-size)
                                         (.@ b hidden-dim)
                                         (mesh-gateway-model-spec-weight-dtype sp)
                                         (mesh-gateway-model-spec-attention-kind sp)
                                         (mesh-gateway-model-spec-ffn-kind sp)
                                         (.@ b wave)
                                         (.@ b k-max))))
                         (push-unwind! (lambda () (close-scheme-model-bundle! b)))
                         (when (pair? (cdr specs))
                           (cbf-admit-or-breathe! (.@ b spine-wf) 220 380 min-headroom-mb: 4096))
                         (lp (cdr specs) (cons (cons sp-live b) acc))))))
                 (live-specs (map car slot-pairs))
                 (last-slot  (cdar (reverse slot-pairs)))
                 (m0  (memory-audit-4metric (.@ last-slot spine-wf)))
                 (p0  (%req-key m0 'phys-footprint-mb))
                 (mt0 (%req-key m0 'mtl-alloc-mb))
                 (hr0 (%req-key m0 'darwin-headroom-mb))
                 (rs0 (%req-key m0 'resident-mb))
                 (gw-ctrl (new-mesh-gateway-ctrl
                            max-conns:        p-max-conns
                            active-models:    live-specs
                            init-phys-mb:     p0
                            init-mtl-mb:      mt0
                            init-headroom-mb: hr0
                            init-resident-mb: rs0))
                 (qslot (or (%find-slot-by-family-hint slot-pairs "qwen") (cdar slot-pairs)))
                 (gslot (or (%find-slot-by-family-hint slot-pairs "gemma") last-slot))
                 (gw (.o (:: @ UnifiedMeshServingGateway.)
                         port:            p-port
                         wave:            p-wave
                         k-max:           p-k-max
                         ctrl:            gw-ctrl
                         model-slots:     slot-pairs
                         emmu-cache:      ec
                         emmu-feedback:   fb
                         emmu-escape:     esc
                         wormhole:        wh
                         predictive:      pd
                         universal-basis: ub
                         cross-transfer:  cm
                         cluster-router:  cr
                         paged-bank:      pb
                         plas-state:      ps
                         lifecycle:       lc
                         qwen-slot:       qslot
                         gemma-slot:      gslot
                         gpu-mutex:       (make-completion-fifo-gate 'unified-8d-gpu)
                         server-box:      (make-atomic-box #f)
                         thread-box:      (make-atomic-box #f)
                         running-box:     (make-atomic-box #f))))
            (%materialize-gateway-slots! gw)))))))

;; Open a serving gateway directly from `Runtime.config`'s unified `models` domain
;; and attach `rt` so live `/v1/admin/config/models/*` reloads sync `/v1/models` automatically.
(def (open-mesh-gateway-from-dynamic-config!
       rt
       path-bindings: (path-bindings '())
       port: (p-port 19472) wave: (p-wave 32) k-max: (p-k-max 4)
       pack-path: (p-pack (runtime-scratch-path "idwr_emmu_cache.kpack"))
       fresh-pack?: (p-fresh-pack? #t)
       lock-pack?: (p-lock-pack? #t)
       max-active-conns: (p-max-conns +mesh-gateway-default-max-conns+))
  (unless (dynamic-config-runtime? rt)
    (error "open-mesh-gateway-from-dynamic-config!: expected dynamic-config-runtime" rt))
  (let ((specs (mesh-gateway-models-from-dynamic-config rt path-bindings)))
    (unless (pair? specs)
      (error "open-mesh-gateway-from-dynamic-config!: models domain yielded empty catalog"))
    (let ((gw (open-mesh-gateway-from-profiles!
                specs
                port: p-port wave: p-wave k-max: p-k-max
                pack-path: p-pack fresh-pack?: p-fresh-pack? lock-pack?: p-lock-pack?
                max-active-conns: p-max-conns)))
      (mesh-gateway-attach-dynamic-config! (.@ gw ctrl) rt path-bindings)
      gw)))

;; Backwards-compatible dual-model convenience wrapper delegating to `open-mesh-gateway-from-profiles!`.
(def (open-mesh-gateway! qwen-gguf qwen-kidx gemma-gguf gemma-kidx
                         port: (p-port 19472) wave: (p-wave 32) k-max: (p-k-max 4)
                         pack-path: (p-pack (runtime-scratch-path "idwr_emmu_cache.kpack"))
                         fresh-pack?: (p-fresh-pack? #t)
                         lock-pack?: (p-lock-pack? #t)
                         max-active-conns: (p-max-conns +mesh-gateway-default-max-conns+))
  (let ((specs
          (list
            (mesh-gateway-profile-model-spec
              'qwen4-35b-a3b-moe qwen-gguf qwen-kidx
              id: "qwen4-35b-a3b" label: "Qwen4-35B-A3B"
              size-gb: 29.23 early-layer: 24 wave: p-wave k-max: p-k-max)
            (mesh-gateway-profile-model-spec
              'gemma4-26b-a4b-moe gemma-gguf gemma-kidx
              id: "gemma-4-26b-a4b" label: "Gemma-4-26B-A4B"
              size-gb: 13.43 early-layer: 16 wave: p-wave k-max: p-k-max))))
    (open-mesh-gateway-from-profiles!
      specs
      port: p-port wave: p-wave k-max: p-k-max
      pack-path: p-pack fresh-pack?: p-fresh-pack? lock-pack?: p-lock-pack?
      max-active-conns: p-max-conns)))

(def (close-mesh-gateway! gw)
  (let ((ctrl (.@ gw ctrl)))
    ;; Exact-once atomic terminal close: subsequent calls are safe no-ops.
    (when (mesh-gateway-try-begin-close! ctrl)
      (atomic-box-set! (.@ gw running-box) #f)
      (let ((srv (atomic-box-take! (.@ gw server-box))))
        (when srv
          (with-exception-catcher %mesh-gateway-exec-record-fault-false! (lambda () (host-port-close! srv)))))
      (mesh-gateway-wait-drain! ctrl 200)
      (let* ((slot-closes
               (if (.has? gw model-slots)
                 (map (lambda (pair)
                        (lambda () (close-scheme-model-bundle! (cdr pair))))
                      (reverse (.@ gw model-slots)))
                 (list (lambda () (close-scheme-model-bundle! (.@ gw gemma-slot)))
                       (lambda () (close-scheme-model-bundle! (.@ gw qwen-slot)))))))
        (mesh-gateway-unwind-resources!
          (append
            (list
              (lambda () (stop-periodic-checkpoint-scheduler! gw))
              (lambda () (close-plas-serving-state! (.@ gw plas-state)))
              (lambda () (close-paged-multiturn-bank! (.@ gw paged-bank)))
              (lambda () (close-spectral-cluster-router! (.@ gw cluster-router)))
              (lambda () (close-cross-model-emmu-transfer! (.@ gw cross-transfer)))
              (lambda () (close-universal-spectral-basis! (.@ gw universal-basis)))
              (lambda () (close-mesh-emmu-escape! (.@ gw emmu-escape)))
              (lambda () (close-mesh-emmu-feedback! (.@ gw emmu-feedback)))
              (lambda () (close-mesh-emmu-cache! (.@ gw emmu-cache))))
            slot-closes
            (list
              (lambda () (packstore-writer-lock-release! (.@ gw lifecycle))))))))))

(def (mesh-gateway-telemetry-alist gw)
  (let* ((base (mesh-gateway-sync-telemetry-alist (.@ gw ctrl)))
         (et   (emmu-cache-telemetry-alist (.@ gw emmu-cache)))
         (ft   (emmu-feedback-telemetry-alist (.@ gw emmu-feedback)))
         (xt   (emmu-escape-telemetry-alist (.@ gw emmu-escape)))
         (wt   (wormhole-telemetry-alist (.@ gw wormhole)))
         (pt   (predictive-telemetry-alist (.@ gw predictive)))
         (ut   (universal-basis-telemetry-alist (.@ gw universal-basis)))
         (ct   (cross-model-transfer-telemetry-alist (.@ gw cross-transfer)))
         (mt   (spectral-cluster-telemetry-alist (.@ gw cluster-router)))
         (pt2  (paged-multiturn-telemetry-alist (.@ gw paged-bank)))
         (lt   (gateway-lifecycle-telemetry-alist (.@ gw lifecycle))))
    (append base et ft xt wt pt ut ct mt pt2 lt)))

;; Dynamically resolves the requested model string against configured `model-slots`.
(def (mesh-gateway-select-slot gw model-str)
  (let ((pairs (if (.has? gw model-slots) (.@ gw model-slots) '()))
        (spec  (mesh-gateway-find-model-spec (.@ gw ctrl) model-str)))
    (cond
     ((and spec (pair? pairs))
      (let ((tid (mesh-gateway-model-spec-id spec)))
        (let lp ((ps pairs))
          (cond
           ((null? ps) (cdar pairs))
           ((string=? (mesh-gateway-model-spec-id (caar ps)) tid) (cdar ps))
           (else (lp (cdr ps)))))))
     ((pair? pairs) (cdar pairs))
     ((and (string? model-str)
           (http-str-find-sub (string-downcase model-str) "gemma" 0)
           (.has? gw gemma-slot))
      (.@ gw gemma-slot))
     (else (.@ gw qwen-slot)))))

;; Pre-SSE single-pass stability guard + off-lock SSE egress frontier commit (`ADS-2a/4a/5b/7a`).
;; Zero overhead when `mesh-gateway-stability-enabled?` is `#f`.
;; Returns `(values emitted-pieces stability-regime)` after advancing `committed-egress`
;; strictly AFTER each `stream-cb` chunk flushes off-lock.
(def (mesh-gateway-apply-stability-and-stream!
       ctrl tok-ids-s32 pieces stream-cb
       open-delim-stack: (open-delims '())
       legal-close?:     (legal-close? #f)
       eos-shortlisted?: (eos-shortlisted? #f)
       info-exhausted?:  (info-exhausted? #f))
  (let ((br (and (mesh-gateway-stability-enabled? ctrl)
                 (mesh-gateway-stability-bridge ctrl))))
    (if (not (stability-wavefront-bridge? br))
      (begin
        (when (and stream-cb (pair? pieces))
          (let lp ((ps pieces) (k 0))
            (when (pair? ps)
              (stream-cb (car ps) k)
              (lp (cdr ps) (fx+ k 1))))
          (mesh-gateway-record-sse-offlock-chunks! ctrl (length pieces)))
        (values pieces 'disabled))
      (let* ((n-toks (if (s32vector? tok-ids-s32) (s32vector-length tok-ids-s32) 0))
             (per?   (and (fx>= n-toks 2) (detect-periodic-token-tail? tok-ids-s32 n-toks 8 2)))
             (st0    (stability-bridge-stats br))
             (eg0    (let ((p (assq 'committed-egress st0))) (if p (cdr p) 0)))
             (ev     (make-stability-step-evidence
                       legal-close?
                       eos-shortlisted?
                       (or per? info-exhausted?)
                       per?
                       (not per?)
                       (if per? 2 0)
                       eg0
                       #t))
             (rcpt   (stability-bridge-step-wave!
                       br ev
                       d-obs: (if per? 0 64)
                       open-delim-stack: open-delims
                       periodic-draft-span?: per?
                       raw-draft-len: (fxmax 0 (fx- n-toks 1))))
             (reg    (stability-wave-receipt-regime rcpt))
             (trl    (stability-wave-receipt-closure-trailer rcpt))
             (kept   (if (and per? (pair? pieces) (fx> (length pieces) 1))
                       (let ((half (fxmax 1 (quotient (length pieces) 2))))
                         (let take-lp ((xs pieces) (k half) (acc '()))
                           (if (or (fx<= k 0) (null? xs))
                             (reverse acc)
                             (take-lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))
                       pieces))
             (final-pcs (if (and (string? trl) (fx> (string-length trl) 0))
                          (append kept (list trl))
                          kept))
             (n-final   (length final-pcs))
             (st1       (stability-bridge-stats br))
             (cur1      (let ((p (assq 'cursor-pos st1))) (if p (cdr p) 0)))
             (delta     (fx- (fx+ eg0 n-final) cur1)))
        (when (fx> delta 0)
          (stability-bridge-commit-partial-wave! br delta delta))
        (when (and stream-cb (pair? final-pcs))
          (let lp ((ps final-pcs) (k 0) (eg eg0))
            (when (pair? ps)
              (stream-cb (car ps) k)
              (let ((next-eg (fx+ eg 1)))
                (stability-bridge-advance-egress! br next-eg)
                (lp (cdr ps) (fx+ k 1) next-eg))))
          (mesh-gateway-record-sse-offlock-chunks! ctrl (length final-pcs)))
        (values final-pcs reg)))))

;; Execute inference under native `:std/sync/mutex-guard` (`gpu-mutex`)
;; and stream decoded SSE pieces strictly AFTER releasing `gpu-mutex`.
(def (mesh-gateway-execute-inference!
       gw model-str prompt-text max-tokens session-id tenant-dom stream-cb
       paged-bank?: (p-paged? #f) k-max-cap: (p-kcap 2)
       max-clusters-per-tenant: (p-max-cl #f))
  (let ((ctrl (.@ gw ctrl)))
    (if (mesh-gateway-closed? ctrl)
      '((ok . #f) (status . 503) (error . "gateway_closed"))
      (let-values (((res pieces emit-ids)
                    (mesh-gateway-with-gpu-lock gw
                      (lambda ()
                        (let* ((t0   (host-clock-now-s))
                               (slot (mesh-gateway-select-slot gw model-str)))
                          (if (and p-paged?
                                   (not (paged-multiturn-check-tenant!
                                          (.@ gw paged-bank) (.@ gw emmu-cache)
                                          session-id tenant-dom (.@ slot id))))
                            (values '((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")) '() #f)
                            (let* ((wave   (.@ slot wave))
                                   (k-max  (.@ slot k-max))
                                   (H      (.@ slot hidden-dim))
                                   (layers (.@ slot layers))
                                   (tok    (atomic-box-ref (.@ slot tok-box)))
                                   (tbuf   (make-s32vector 128 0))
                                   (ntok   (max 1 (gguf-tok-encode-into! tok prompt-text tbuf 128)))
                                   (wtids  (make-u32vector wave 0))
                                   (_      (let lp ((i 0))
                                             (when (fx< i wave)
                                               (u32vector-set! wtids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                                               (lp (fx+ i 1)))))
                                   (wemb   (make-f32vector (* wave H) 0.0))
                                   (em     (zerocopy-embd-lookup-wave! (.@ slot embd-head) wtids wemb))
                                   (hout   (make-f32vector (* wave H) 0.0))
                                   (drr    (run-zerocopy-dense-router-all! (.@ slot dense-router) wemb wave k-max hout))
                                   (eids   (%req-key drr 'eids-u32))
                                   (wts    (%req-key drr 'wts-f32))
                                   (_      (if (not (atomic-box-ref (.@ slot pinned-box)))
                                             (let ((top-exp (mesh-gateway-extract-top-experts
                                                              eids layers wave k-max (%req-key drr 'n-experts))))
                                               (bundle-pin-initial-spine! slot top-exp))
                                             (let* ((l0-cnt (fx* wave k-max))
                                                    (l0-obs (make-u32vector l0-cnt 0)))
                                               (let lp ((i 0))
                                                 (when (fx< i l0-cnt)
                                                   (u32vector-set! l0-obs i (u32vector-ref eids i))
                                                   (lp (fx+ i 1))))
                                               (bundle-observe-and-migrate-spine! slot 0 l0-obs (u32vector-ref eids 0) #f))))
                                   (pb-res (if p-paged?
                                             (paged-multiturn-step!
                                               (.@ gw paged-bank) (.@ gw emmu-cache)
                                               session-id tenant-dom (.@ slot id)
                                               wemb wts wave k-max H prompt-text p-kcap
                                               max-clusters-per-tenant:
                                                 (or p-max-cl (atomic-box-ref (.@ (.@ gw lifecycle) max-clusters-per-tenant-box))))
                                             #f)))
                              (if (and p-paged? (let ((okp (assoc 'ok pb-res))) (and okp (not (cdr okp)))))
                                (begin
                                  (when (= (%req-key pb-res 'status) 429)
                                    (let ((lc (.@ gw lifecycle)))
                                      (atomic-box-update! (.@ lc tenant-quota-rejects-box) (lambda (cur) (+ cur 1)))))
                                  (values pb-res '() #f))
                                (let* ((ec-res (if p-paged?
                                                 #f
                                                 (emmu-cache-publish-turn!
                                                   (.@ gw emmu-cache) session-id tenant-dom
                                                   (.@ slot id) wemb wave H prompt-text)))
                                       (eg     (if p-paged?
                                                 #f
                                                 (endogenous-self-gate! (%req-key ec-res 'spectral-bank) wemb wts wave k-max
                                                   escape-thresh-milli: 500 risk-thresh-milli: 600 exit-conf-thresh-milli: 500)))
                                       (dmask  (if p-paged? (%req-key pb-res 'dirty-mask) (.@ eg dirty-mask-u32)))
                                       (ndirt  (if p-paged? (%req-key pb-res 'ood-flagged) (.@ eg n-dirty-flagged)))
                                       (econf  (if p-paged? (%req-key pb-res 'endo-conf) (.@ eg endo-conf-milli)))
                                       (eg-us  (if p-paged? (%req-key pb-res 'wall-us) (.@ eg wall-us)))
                                       (eg-nan (if p-paged? (%req-key pb-res 'nan-inf) (.@ eg nan-inf)))
                                       (eg-anb (if p-paged? 0 (.@ eg anon-slab-bytes)))
                                       (partial-ood? (and (> ndirt 0) (< ndirt wave)))
                                       (gate-conf    (if partial-ood? (max econf 650) econf))
                                       (ee     (run-depth-gated-from-embd! (.@ slot dw-ctrl) wemb eids wts
                                                 k-max 2 900 4 SLDA-ALIGN-L2-LDA gate-conf #t))
                                       (stop-l (%req-key ee 'final-layer-idx))
                                       (par    (%req-key ee 'final-parity))
                                       (hpark  (make-f32vector (* wave H) 0.0))
                                       (_      (continuation-park! (.@ slot spine-wf) stop-l par hpark))
                                       (_      (let ((n (f32vector-length hpark)))
                                                 (let lp ((i 0))
                                                   (when (fx< i n)
                                                     (f32vector-set! hpark i (+ (f32vector-ref hpark i) (f32vector-ref hout i)))
                                                     (lp (fx+ i 1))))))
                                       (escalated? (and (> ndirt 0) (< stop-l layers)))
                                       (cg-res (if escalated?
                                                 (cegar-microslice-resume! (.@ slot spine-wf) hpark dmask eids wts
                                                   k-max: k-max k-min: 2 tau-milli: 900 max-cold: 6
                                                   align-mode: SLDA-ALIGN-L2-LDA
                                                   start-layer: stop-l end-layer: layers full-wave-tokens: wave)
                                                 #f))
                                       (hfinal (if cg-res (.@ cg-res merged-f32) hpark))
                                       (lm     (zerocopy-lm-head-neon-wave! (.@ slot embd-head) hfinal wave 16 8))
                                       (aids   (%req-key lm 'argmax-ids))
                                       (nemit  (min (max 1 max-tokens) 12))
                                       (etids  (make-s32vector nemit 0))
                                       ;; Decode all pieces in memory; stream strictly outside gpu-mutex!
                                       (pcs    (let lp ((k 0) (acc '()))
                                                 (if (fx>= k nemit)
                                                   (reverse acc)
                                                   (let* ((pos (modulo (+ (- ntok 1) k) wave))
                                                          (tid (u32vector-ref aids pos))
                                                          (_   (s32vector-set! etids k tid))
                                                          (raw (gguf-tok-decode-piece tok tid))
                                                          (pc  (if (fx> (string-length raw) 0) raw " ")))
                                                     (lp (fx+ k 1) (cons pc acc))))))
                                       (ma     (memory-audit-4metric (.@ slot spine-wf)))
                                       (phys   (%req-key ma 'phys-footprint-mb))
                                       (mtl    (%req-key ma 'mtl-alloc-mb))
                                       (hr     (%req-key ma 'darwin-headroom-mb))
                                       (resm   (%req-key ma 'resident-mb))
                                       (wall-ms (* 1000.0 (- (host-clock-now-s) t0)))
                                       (anon-d (+ (%req-key em 'anon-weight-slab-bytes)
                                                  (%req-key lm 'anon-weight-slab-bytes)
                                                  eg-anb)))
                                  (mesh-gateway-record-inference-stats!
                                    ctrl
                                    (.@ slot id)
                                    nemit
                                    (and (= ndirt 0) (< stop-l layers))
                                    escalated?
                                    phys mtl hr resm anon-d eg-nan
                                    (= (%req-key lm 'neon-used) 1)
                                    (inexact->exact (round eg-us)))
                                  (values
                                    `((model        . ,(.@ slot id))
                                      (text         . ,(apply string-append pcs))
                                      (n-tokens     . ,nemit)
                                      (wall-ms      . ,(/ (round (* wall-ms 10.0)) 10.0))
                                      (endo-us      . ,(inexact->exact (round eg-us)))
                                      (endo-conf    . ,econf)
                                      (ood-flagged  . ,ndirt)
                                      (path         . ,(cond (escalated? "cegar-surgical-tail")
                                                             ((< stop-l layers) "endo-early-exit")
                                                             (else "full-depth-ood")))
                                      (phys-mb      . ,phys)
                                      (mtl-mb       . ,mtl)
                                      (headroom-mb  . ,hr)
                                      (emmu-slot    . ,(if p-paged? (%req-key pb-res 'emmu-slot) (%req-key ec-res 'slot-idx)))
                                      (emmu-epoch   . ,(if p-paged? (%req-key pb-res 'emmu-epoch) (%req-key ec-res 'epoch-gen)))
                                      (emmu-ghost   . ,(if p-paged? (%req-key pb-res 'emmu-ghost) (%req-key ec-res 'ghost-hit)))
                                      (emmu-hspine  . ,(if p-paged? (%req-key pb-res 'emmu-hspine) (%req-key ec-res 'h-spine-hex)))
                                      (emmu-phase   . ,(if p-paged? (%req-key pb-res 'emmu-phase) (%req-key ec-res 'phase)))
                                      (paged-active . ,(if p-paged? (%req-key pb-res 'paged-active-clusters) 0))
                                      (paged-total  . ,(if p-paged? (%req-key pb-res 'paged-total-clusters) 0))
                                      (paged-parked . ,(if p-paged? (%req-key pb-res 'paged-cold-parked) 0))
                                      (paged-uniq   . ,(if p-paged? (%req-key pb-res 'paged-unique-subwords) 0))
                                      (paged-recall . ,(if p-paged? (%req-key pb-res 'paged-recalled) 0))
                                      (paged-rsys   . ,(if p-paged? (%req-key pb-res 'paged-recall-syscalls) 0))
                                      (paged-ham    . ,(if p-paged? (%req-key pb-res 'paged-ghost-hamming) 0)))
                                    pcs etids))))))))))
        ;; Off-lock SSE chunk streaming with opt-in ADS-1..8 stability & egress frontier commit!
        (mesh-gateway-apply-stability-and-stream! ctrl emit-ids pieces stream-cb)
        res))))
