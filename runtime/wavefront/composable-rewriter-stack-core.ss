;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core C4-Ordered Composable Rewriter Stack State, Hook Registries,
;;; Canonical Sync, Layer Setters, Active Accessors, & Turn-Reset Hooks
;;; (`runtime/wavefront/composable-rewriter-stack-core.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutex, ZERO new CLI flags or env vars.

(import :std/sync/atomic :std/sync/concurrent
        "graph-dispatch-encoder.ss"
        "superstage-fusion-rewriter.ss"
        "gpu-weight-arena.ss"
        "q4k-gpu-weight-arena.ss"
        "super32-graph-rewriter.ss"
        "mimo-flash-rewriter.ss"
        "super-topm-rewriter.ss"
        "mimo-sparse-topm-driver.ss"
        "certified-super32-driver.ss"
        "holographic-router-tap.ss"
        "holographic-moe-corouter.ss"
        "logit-entropy-sensor.ss"
        "persistent-megakernel-rewriter.ss")

(export
  (struct-out c4-rewriter-stack)
  create-c4-rewriter-stack
  c4-rewriter-stack-sync!
  c4-register-post-tap-hook!
  c4-register-pre-submit-hook!
  c4-rewriter-stack-set-superstage!
  c4-rewriter-stack-attach-superstage!
  c4-rewriter-stack-set-q4gpu!
  c4-rewriter-stack-set-q4kgpu!
  c4-rewriter-stack-set-pvm!
  c4-rewriter-stack-set-super32!
  c4-rewriter-stack-set-mimo-flash!
  c4-rewriter-stack-set-super-topm!
  c4-rewriter-stack-set-mimo-sparse-topm!
  c4-rewriter-stack-set-certified-super32!
  c4-rewriter-stack-set-holographic-tap!
  c4-rewriter-stack-set-holographic-moe-corouter!
  c4-rewriter-stack-set-logit-entropy-sensor!
  c4-rewriter-stack-q4gpu-arena
  c4-rewriter-stack-active-mimo-flash
  c4-rewriter-stack-active-mimo-sparse-topm
  c4-rewriter-stack-active-certified-super32
  c4-rewriter-stack-active-holographic-tap
  c4-rewriter-stack-active-holographic-moe-corouter
  c4-rewriter-stack-active-logit-entropy-sensor
  c4-rewriter-stack-requires-full-kv?
  c4-rewriter-stack-on-turn-reset!
  c4-rewriter-stack-sync-hologram-after-prefill!
  c4-rewriter-stack-active-layers
  c4-rewriter-stack-with-pvm-suspended
  composable-rewriter-stack-fault-count
  reset-composable-rewriter-stack-fault-count!
  %composable-rewriter-stack-record-fault!)

(def *composable-rewriter-stack-fault-count* (make-atomic-fxbox 0))
(def (composable-rewriter-stack-fault-count) => :fixnum
  (atomic-fxbox-ref *composable-rewriter-stack-fault-count* (memory-order acquire)))
(def (reset-composable-rewriter-stack-fault-count!) => :void
  (atomic-fxbox-set! *composable-rewriter-stack-fault-count* 0 (memory-order release)) (void))
(def (%composable-rewriter-stack-record-fault! _e)
  (atomic-fxbox-fetch-add! *composable-rewriter-stack-fault-count* 1 (memory-order relaxed)) (void))

;; SB-18: Per-`tenc` auxiliary post-op tap registry (`dflash-mtap` / `dflash-taps`)
;; preserved cleanly across every `c4-rewriter-stack-sync!` with strict idempotency.
(def +c4-post-tap-hooks+ (make-concurrent-table 8 eq? eq?-hash))
(def +c4-post-tap-base-hooks+ (make-concurrent-table 8 eq? eq?-hash))

(def (%c4-chain-post-tap-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (def cur  (graph-tape-encoder-post-op-hook tenc))
  (def ctag (and cur (car cur)))
  (def base (if (and (pair? ctag) (eq? (car ctag) 'c4-post-tap))
              (concurrent-table-ref +c4-post-tap-base-hooks+ tenc #f)
              (begin
                (if cur
                  (concurrent-table-set! +c4-post-tap-base-hooks+ tenc cur)
                  (concurrent-table-delete! +c4-post-tap-base-hooks+ tenc))
                cur)))
  (def pfn  (and base (cdr base)))
  (def ptag (and base (car base)))
  (graph-tape-set-post-op-hook! tenc (list 'c4-post-tap tag ptag)
    (lambda (op-i op B emit-tg! mark-nd!)
      (when pfn (pfn op-i op B emit-tg! mark-nd!))
      (leaf-fn op-i op B emit-tg! mark-nd!)))
  (void))

(def (c4-register-post-tap-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (concurrent-table-set! +c4-post-tap-hooks+ tenc (cons tag leaf-fn))
  (%c4-chain-post-tap-hook! tenc tag leaf-fn)
  (void))

;; SB-18b: Per-`tenc` auxiliary pre-submit hook registry (`dflash-tap-rows`) preserved
;; across every `c4-rewriter-stack-sync!` with strict idempotency.
(def +c4-pre-submit-hooks+ (make-concurrent-table 8 eq? eq?-hash))
(def +c4-pre-submit-base-hooks+ (make-concurrent-table 8 eq? eq?-hash))

(def (%c4-chain-pre-submit-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (def cur  (graph-tape-encoder-pre-submit-hook tenc))
  (def ctag (and cur (car cur)))
  (def base (if (and (pair? ctag) (eq? (car ctag) 'c4-pre-submit))
              (concurrent-table-ref +c4-pre-submit-base-hooks+ tenc #f)
              (begin
                (if cur
                  (concurrent-table-set! +c4-pre-submit-base-hooks+ tenc cur)
                  (concurrent-table-delete! +c4-pre-submit-base-hooks+ tenc))
                cur)))
  (def pfn  (and base (cdr base)))
  (def ptag (and base (car base)))
  (graph-tape-set-pre-submit-hook! tenc (list 'c4-pre-submit tag ptag)
    (lambda (enc op-start op-end B pos0 lm? akb)
      (leaf-fn enc op-start op-end B pos0 lm? akb)
      (when pfn (pfn enc op-start op-end B pos0 lm? akb))))
  (void))

(def (c4-register-pre-submit-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (concurrent-table-set! +c4-pre-submit-hooks+ tenc (cons tag leaf-fn))
  (%c4-chain-pre-submit-hook! tenc tag leaf-fn)
  (void))

(defstruct c4-rewriter-stack
  (external-prev        ;; saved external `op-rewriter` `(tag . fn)` or `#f`
   external-pre-sub     ;; saved external `pre-submit-hook` `(tag . fn)` or `#f`
   external-post-op     ;; saved external `post-op-hook` `(tag . fn)` or `#f`
   superstage-bank      ;; `#f` or `superstage-fusion-bank`
   q4gpu-entry          ;; `#f` or `(vector arena mode min-b max-b)`
   q4kgpu-entry         ;; `#f` or `(vector arena min-b max-b)`
   pvm-bank             ;; `#f` or `persistent-megakernel-bank`
   super32-bank         ;; `#f` or `super32-layer-bank`
   mimo-flash-bank      ;; `#f` or `mimo-flash-bank`
   super-topm-bank      ;; `#f` or `super-topm-bank`
   mimo-sparse-topm     ;; `#f` or `mimo-sparse-topm-bank`
   certified-super32    ;; `#f` or `certified-super32-bank`
   holographic-tap      ;; `#f` or `holographic-router-tap`
   holographic-moe-cr   ;; `#f` or `holographic-moe-corouter`
   logit-entropy-sens   ;; `#f` or `logit-entropy-sensor`
   (installed? : :boolean))
  final: #t
  id: tao3k/kontinuum#c4-rewriter-stack)

(def (create-c4-rewriter-stack) => c4-rewriter-stack
  (make-c4-rewriter-stack #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f))

(def (%restore-raw-rewriter! (tenc : graph-tape-encoder) prev prev-ps prev-po) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (concurrent-table-delete! +c4-pre-submit-base-hooks+ tenc)
  (if prev-ps
    (graph-tape-set-pre-submit-hook! tenc (car prev-ps) (cdr prev-ps))
    (graph-tape-clear-pre-submit-hook! tenc))
  (concurrent-table-delete! +c4-post-tap-base-hooks+ tenc)
  (if prev-po
    (graph-tape-set-post-op-hook! tenc (car prev-po) (cdr prev-po))
    (graph-tape-clear-post-op-hook! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

;; Deterministically rebuild ALL three `tenc` hook planes in strict canonical C4 order.
(def (c4-rewriter-stack-sync! (stack : c4-rewriter-stack)
                              (tenc : graph-tape-encoder)) => :void
  (using (st stack :- c4-rewriter-stack)
    (let ((any-active?
            (and (or st.superstage-bank st.q4gpu-entry st.q4kgpu-entry st.pvm-bank st.super32-bank st.mimo-flash-bank
                     st.super-topm-bank st.mimo-sparse-topm st.certified-super32
                     st.holographic-tap st.holographic-moe-cr st.logit-entropy-sens)
                 #t)))
      (when (or any-active? st.installed?)
        (when (and any-active? (not st.installed?))
          (set! st.external-prev (graph-tape-encoder-op-rewriter tenc))
          (let ((ps (graph-tape-encoder-pre-submit-hook tenc)))
            (set! st.external-pre-sub
              (if (and (pair? ps) (pair? (car ps)) (eq? (caar ps) 'c4-pre-submit)) #f ps)))
          (let ((po (graph-tape-encoder-post-op-hook tenc)))
            (set! st.external-post-op
              (if (and (pair? po) (pair? (car po)) (eq? (caar po) 'c4-post-tap)) #f po)))
          (set! st.installed? #t))
        (%restore-raw-rewriter! tenc st.external-prev st.external-pre-sub st.external-post-op)
        (if (not any-active?)
          (begin
            (set! st.external-prev #f)
            (set! st.external-pre-sub #f)
            (set! st.external-post-op #f)
            (set! st.installed? #f))
          (begin
            (when (superstage-fusion-bank? st.superstage-bank)
              (superstage-fusion-bank-install-rewriter!
                tenc (:- st.superstage-bank superstage-fusion-bank)))
            (when (vector? st.q4gpu-entry)
              (let ((q4 (:- st.q4gpu-entry :vector)))
                (q4gpu-arena-install-rewriter!
                  (:- (vector-ref q4 0) q4gpu-weight-arena)
                  tenc (vector-ref q4 1) (vector-ref q4 2) (vector-ref q4 3))))
            (when (vector? st.q4kgpu-entry)
              (let ((q4k (:- st.q4kgpu-entry :vector)))
                (q4kgpu-arena-install-rewriter!
                  (:- (vector-ref q4k 0) q4kgpu-weight-arena)
                  tenc (vector-ref q4k 1) (vector-ref q4k 2))))
            (when (persistent-megakernel-bank? st.pvm-bank)
              (persistent-megakernel-bank-install-rewriter!
                tenc (:- st.pvm-bank persistent-megakernel-bank)))
            (when (super32-layer-bank? st.super32-bank)
              (super32-layer-bank-install-rewriter!
                tenc (:- st.super32-bank super32-layer-bank)))
            (when (mimo-flash-bank? st.mimo-flash-bank)
              (mimo-flash-bank-install-rewriter!
                tenc (:- st.mimo-flash-bank mimo-flash-bank)))
            (when (super-topm-bank? st.super-topm-bank)
              (super-topm-bank-install-rewriter!
                tenc (:- st.super-topm-bank super-topm-bank)))
            (when (mimo-sparse-topm-bank? st.mimo-sparse-topm)
              (mimo-sparse-topm-bank-install-rewriter!
                tenc (:- st.mimo-sparse-topm mimo-sparse-topm-bank)))
            (when (certified-super32-bank? st.certified-super32)
              (certified-super32-bank-install-rewriter!
                tenc (:- st.certified-super32 certified-super32-bank)))
            (when (logit-entropy-sensor? st.logit-entropy-sens)
              (logit-entropy-sensor-install!
                tenc (:- st.logit-entropy-sens logit-entropy-sensor)))
            (when (holographic-moe-corouter? st.holographic-moe-cr)
              (holographic-moe-corouter-install!
                tenc (:- st.holographic-moe-cr holographic-moe-corouter)))
            (when (holographic-router-tap? st.holographic-tap)
              (holographic-router-tap-install!
                tenc (:- st.holographic-tap holographic-router-tap)))))
        (let ((ps (concurrent-table-ref +c4-pre-submit-hooks+ tenc #f)))
          (when (pair? ps) (%c4-chain-pre-submit-hook! tenc (car ps) (cdr ps))))
        (let ((pt (concurrent-table-ref +c4-post-tap-hooks+ tenc #f)))
          (when (pair? pt) (%c4-chain-post-tap-hook! tenc (car pt) (cdr pt)))))))
  (void))

(def (c4-rewriter-stack-set-superstage! (stack : c4-rewriter-stack)
                                        (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.superstage-bank (if (superstage-fusion-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-attach-superstage! (stack : c4-rewriter-stack)
                                           (tenc : graph-tape-encoder))
  (def bank (superstage-fusion-bank-discover! tenc))
  (if (superstage-fusion-bank-any-plan? bank)
    (begin
      (c4-rewriter-stack-set-superstage! stack tenc bank)
      bank)
    #f))

(def (c4-rewriter-stack-set-q4gpu! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) arena
                                   mode: (mode : :symbol := 'pareto-f32)
                                   min-b: (min-b : :fixnum := 1) max-b: (max-b : :fixnum := 64)) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.q4gpu-entry (if (q4gpu-weight-arena? arena) (vector arena mode min-b max-b) #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-q4kgpu! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) arena
                                    min-b: (min-b : :fixnum := 3) max-b: (max-b : :fixnum := 64)) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.q4kgpu-entry (if (q4kgpu-weight-arena? arena) (vector arena min-b max-b) #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-pvm! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.pvm-bank (if (persistent-megakernel-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-super32! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.super32-bank (if (super32-layer-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-mimo-flash! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.mimo-flash-bank (if (mimo-flash-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-super-topm! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.super-topm-bank (if (super-topm-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-mimo-sparse-topm! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.mimo-sparse-topm (if (mimo-sparse-topm-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-certified-super32! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.certified-super32 (if (certified-super32-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-holographic-tap! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) tap) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.holographic-tap (if (holographic-router-tap? tap) tap #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-holographic-moe-corouter! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) cr) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.holographic-moe-cr (if (holographic-moe-corouter? cr) cr #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-logit-entropy-sensor! (stack : c4-rewriter-stack) (tenc : graph-tape-encoder) sens) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.logit-entropy-sens (if (logit-entropy-sensor? sens) sens #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-q4gpu-arena (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (vector? st.q4gpu-entry) (vector-ref (:- st.q4gpu-entry :vector) 0))))

(def (c4-rewriter-stack-active-mimo-flash (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (mimo-flash-bank? st.mimo-flash-bank)
         (not (mimo-flash-bank-freed? (:- st.mimo-flash-bank mimo-flash-bank)))
         st.mimo-flash-bank)))

(def (c4-rewriter-stack-active-mimo-sparse-topm (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (mimo-sparse-topm-bank? st.mimo-sparse-topm)
         (not (mimo-sparse-topm-bank-freed? (:- st.mimo-sparse-topm mimo-sparse-topm-bank)))
         st.mimo-sparse-topm)))

(def (c4-rewriter-stack-active-certified-super32 (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (certified-super32-bank? st.certified-super32)
         (not (certified-super32-bank-freed? (:- st.certified-super32 certified-super32-bank)))
         st.certified-super32)))

(def (c4-rewriter-stack-active-holographic-tap (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (holographic-router-tap? st.holographic-tap)
         (not (holographic-router-tap-freed? (:- st.holographic-tap holographic-router-tap)))
         st.holographic-tap)))

(def (c4-rewriter-stack-active-holographic-moe-corouter (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (holographic-moe-corouter? st.holographic-moe-cr)
         (not (holographic-moe-corouter-freed? (:- st.holographic-moe-cr holographic-moe-corouter)))
         st.holographic-moe-cr)))

(def (c4-rewriter-stack-active-logit-entropy-sensor (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (logit-entropy-sensor? st.logit-entropy-sens)
         (not (logit-entropy-sensor-freed? (:- st.logit-entropy-sens logit-entropy-sensor)))
         st.logit-entropy-sens)))

(def (c4-rewriter-stack-requires-full-kv? (stack : c4-rewriter-stack)) => :boolean
  (using (st stack :- c4-rewriter-stack)
    (and (or (c4-rewriter-stack-active-certified-super32 stack)
             (c4-rewriter-stack-active-mimo-sparse-topm stack)
             (c4-rewriter-stack-active-mimo-flash stack)
             (and (super-topm-bank? st.super-topm-bank)
                  (not (super-topm-bank-freed? (:- st.super-topm-bank super-topm-bank))))
             (super32-layer-bank? st.super32-bank))
         #t)))

(def (c4-rewriter-stack-on-turn-reset! (stack : c4-rewriter-stack)) => :boolean
  (def cr (c4-rewriter-stack-active-holographic-moe-corouter stack))
  (if cr
    (begin (holographic-moe-corouter-clear-slc-ring! (:- cr holographic-moe-corouter)) #t)
    #f))

(def (c4-rewriter-stack-sync-hologram-after-prefill!
       (stack : c4-rewriter-stack) (tenc : graph-tape-encoder)) => :fixnum
  (def tap (c4-rewriter-stack-active-holographic-tap stack))
  (def cr  (c4-rewriter-stack-active-holographic-moe-corouter stack))
  (if (and tap cr)
    (let ((coords (holographic-router-tap-read-coords! (:- tap holographic-router-tap))))
      (if (pair? coords)
        (holographic-moe-corouter-upload-coords! (:- cr holographic-moe-corouter) coords)
        0))
    0))

(def (c4-rewriter-stack-active-layers (stack : c4-rewriter-stack)) => :list
  (using (st stack :- c4-rewriter-stack)
    (let ((acc '()))
      (when st.external-prev (set! acc (cons 'caller-external acc)))
      (when (superstage-fusion-bank? st.superstage-bank) (set! acc (cons 'superstage-fusion acc)))
      (when (vector? st.q4gpu-entry) (set! acc (cons 'q4gpu-arena acc)))
      (when (vector? st.q4kgpu-entry) (set! acc (cons 'q4kgpu-arena acc)))
      (when (persistent-megakernel-bank? st.pvm-bank) (set! acc (cons 'persistent-megakernel acc)))
      (when (super32-layer-bank? st.super32-bank) (set! acc (cons 'super32 acc)))
      (when (mimo-flash-bank? st.mimo-flash-bank) (set! acc (cons 'mimo-flash acc)))
      (when (super-topm-bank? st.super-topm-bank) (set! acc (cons 'super-topm acc)))
      (when (mimo-sparse-topm-bank? st.mimo-sparse-topm) (set! acc (cons 'mimo-sparse-topm acc)))
      (when (certified-super32-bank? st.certified-super32) (set! acc (cons 'certified-super32 acc)))
      (when (holographic-moe-corouter? st.holographic-moe-cr) (set! acc (cons 'holographic-moe-corouter acc)))
      (when (holographic-router-tap? st.holographic-tap) (set! acc (cons 'holographic-router-tap acc)))
      (when (logit-entropy-sensor? st.logit-entropy-sens) (set! acc (cons 'logit-entropy-sensor acc)))
      acc)))

(def (c4-rewriter-stack-with-pvm-suspended (stack : c4-rewriter-stack)
                                           (tenc : graph-tape-encoder) thunk)
  (using (st stack :- c4-rewriter-stack)
    (let ((saved st.pvm-bank))
      (dynamic-wind
        (lambda () (set! st.pvm-bank #f) (c4-rewriter-stack-sync! stack tenc))
        thunk
        (lambda () (set! st.pvm-bank saved) (c4-rewriter-stack-sync! stack tenc))))))
