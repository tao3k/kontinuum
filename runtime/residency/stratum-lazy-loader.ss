;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0074 / ADR-0194: Native Prototype-Object C4 Lazy Expert Loader,
;;; Dynamic Unloader & Precedence Exporter (`runtime/residency/stratum-lazy-loader.ss`).
;;;
;;; 100% pure Gerbil/Gambit Scheme state machine (`runtime/emmu-kv/lazy-overclock.ss`
;;; + `runtime/emmu-kv/lazy-model-extents.ss`) with ZERO C lazy-expert FFI:
;;;   - Multi-parent prototype inheritance `(.def (Leaf. @ [BranchA. BranchB.]) ...)`
;;;     executes unmodified C4 linearization & diamond deduplication automatically.
;;;   - `LazyLoaderProto.`, `LazyExporterProto.`, and `HeadroomGovernorProto.`
;;;     operate directly over the unified pure-Scheme 6-state residency table
;;;     and GGUF 3-segment `(gate, up, down)` physical extent index.
;;;   - Export & rehydration use built-in `:std/encoding/json` + `path-expand`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops still-arena-copy-u8)
        :tao3k/kontinuum/runtime/residency/stratum-lazy-exporter
        :tao3k/kontinuum/runtime/residency/expert-mixin
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 headroom-overclock-desc
                 make-headroom-overclock-desc
                 headroom-overclock-desc-usable-mib
                 headroom-overclock-desc-floor-mib
                 headroom-overclock-desc-cooldown-epochs
                 validate-headroom-overclock-desc!
                 overclock-actuator-plan
                 derive-overclock-actuator-plan
                 MoeHeadroomOverclockPolicy.
                 ResidencyStratum.
                 stratum-append-floor
                 stratum-prepend-dynamic))

(export +lazy-state-cold-mmap+
        +lazy-state-prefetching+
        +lazy-state-hot-resident+
        +lazy-state-pinned-active+
        +lazy-state-draining+
        +lazy-state-exported-warm+
        +oc-lane-amx-pretrans+
        +oc-lane-spec-tree+
        +oc-lane-cow-prefix+
        +oc-lane-lookahead+
        +lazy-no-parked-epoch+
        lazy-word-state
        lazy-word-pins
        lazy-word-c4-rank
        lazy-word-epoch
        ResidencyStratum.
        stratum-append-floor
        stratum-prepend-dynamic
        make-floor-expert-mixin
        make-dynamic-expert-mixin
        build-model-expert-stratum
        LazyLoaderProto.
        LazyExporterProto.
        HeadroomGovernorProto.
        make-lazy-loader-proto
        make-model-lazy-loader-proto
        make-model-headroom-governor-proto
        c4-lazy-handle
        c4-lazy-handle?
        c4-lazy-handle-ctx
        c4-lazy-handle-load-order
        c4-lazy-handle-unload-order
        c4-lazy-handle-create
        c4-lazy-handle-create-from-desc
        c4-model-physical-floor-report
        c4-model-lazy-attach-stratum!
        c4-lazy-handle-destroy!
        c4-lazy-handle-bootstrap-floor!
        c4-lazy-handle-load-stratum!
        c4-lazy-handle-has-node?
        c4-lazy-handle-load-node!
        c4-lazy-handle-pin!
        c4-lazy-handle-unpin!
        c4-lazy-handle-alloc-overclock!
        c4-lazy-handle-shed-overclock!
        c4-lazy-handle-advance-epoch!
        c4-lazy-handle-begin-drain!
        c4-lazy-handle-complete-drain!
        c4-lazy-handle-node-state
        c4-lazy-handle-node-rank
        c4-lazy-handle-node-coords
        c4-lazy-handle-node-floor?
        c4-lazy-handle-mmap-offset
        c4-lazy-handle-segment-count
        c4-lazy-handle-segment-offset
        c4-lazy-handle-segment-len
        c4-lazy-handle-resident-mmap-bytes
        c4-lazy-handle-slot-hits
        c4-lazy-handle-in-hot-pool?
        c4-lazy-handle-sync-hot-pool!
        c4-lazy-handle-verify-hot-pool-0ulp?
        c4-lazy-handle-expert-slab-bytes
        c4-lazy-handle-export-expert-to-addr!
        c4-lazy-handle-import-expert-from-addr!
        c4-lazy-handle-export-expert-slab-u8
        c4-lazy-handle-import-expert-slab-u8!
        c4-lazy-handle-hot-reload-expert!
        c4-lazy-handle-expert-reload-gen
        c4-lazy-handle-mix-expert!
        c4-lazy-handle-remove-mix-expert!
        c4-lazy-handle-pop-weakest-expert!
        c4-lazy-handle-current-proto
        c4-lazy-handle-hot-slab-metal-nocopy?
        c4-lazy-handle-set-cooldown-epochs!
        c4-lazy-handle-cooldown-epochs
        +oc-max-lanes+
        c4-lazy-handle-oc-lane-bytes
        c4-lazy-handle-active-oc-lanes
        c4-lazy-handle-telemetry
        c4-lazy-handle-actuator-plan
        c4-lazy-exporter-export-manifest!
        c4-lazy-exporter-rehydrate-manifest!)

(def +lazy-state-cold-mmap+     0)
(def +lazy-state-prefetching+   1)
(def +lazy-state-hot-resident+  2)
(def +lazy-state-pinned-active+ 3)
(def +lazy-state-draining+      4)
(def +lazy-state-exported-warm+ 5)

(def +oc-lane-amx-pretrans+ 0)
(def +oc-lane-spec-tree+    1)
(def +oc-lane-cow-prefix+   2)
(def +oc-lane-lookahead+    3)
(def +oc-max-lanes+         16)

(def +lazy-no-parked-epoch+ #xFFFFFFFFFFFFFFFF)

(def (lazy-word-state w)   (bitwise-and w #x7))
(def (lazy-word-pins w)    (bitwise-and (arithmetic-shift w -3) #x1FFF))
(def (lazy-word-c4-rank w) (bitwise-and (arithmetic-shift w -16) #xFF))
(def (lazy-word-epoch w)   (bitwise-and (arithmetic-shift w -24) #xFFFFFFFFFF))

(def (%id->str id)
  (if (symbol? id) (symbol->string id) (object->string id)))

;; Model -> attached pure-Scheme `lazy-overclock-ctx` table for live wave hooks
(def *attached-lazy-mu*  (make-completion-fifo-gate 'attached-lazy-ctx))
(def *attached-lazy-map* (make-hash-table-eq))

(def (%register-attached-ctx! model ctx)
  (when model
    (with-completion-fifo-gate *attached-lazy-mu*
      (hash-put! *attached-lazy-map* model ctx))))

(def (%unregister-attached-ctx! model)
  (when model
    (with-completion-fifo-gate *attached-lazy-mu*
      (hash-remove! *attached-lazy-map* model))))

(register-lazy-wave-hook!
  (lambda (model backend-name)
    (let ((ctx (with-completion-fifo-gate *attached-lazy-mu*
                 (hash-ref *attached-lazy-map* model #f))))
      (when ctx
        (lazy-model-record-wave! ctx backend-name)))))

;;; =========================================================================
;;; 1. Unified Pure-Scheme Residency Handle (Standalone & Live Model-Attached)
;;; =========================================================================

(defstruct c4-lazy-handle
  (ctx                         ;; Always a pure-Scheme `lazy-overclock-ctx`
   model                       ;; Live `kont_model_t*` OR `#f` when standalone
   spec-tbl                    ;; hash: node-id -> (id layer expert floor? digest)
   slot->id                    ;; hash: (cons layer expert) -> node-id
   (load-order   : :list)      ;; Exact C4 `.load-ids` from prototype
   (unload-order : :list))     ;; Exact C4 `.unload-ids` from prototype (ZERO floor nodes)
  final: #t)

(def (%index-stratum-specs! load-specs unload-specs set-rank-fn!)
  (let ((spec-tbl (make-hash-table))
        (slot->id (make-hash-table)))
    (for-each
      (lambda (sp)
        (let ((id     (list-ref sp 0))
              (layer  (list-ref sp 1))
              (expert (list-ref sp 2))
              (fl?    (list-ref sp 3)))
          (hash-put! spec-tbl id sp)
          (hash-put! slot->id (cons layer expert) id)
          (when fl?
            (set-rank-fn! layer expert 0))))
      load-specs)
    (let lp ((xs unload-specs) (r (length unload-specs)))
      (unless (null? xs)
        (let ((sp (car xs)))
          (set-rank-fn! (list-ref sp 1) (list-ref sp 2) r)
          (lp (cdr xs) (fx- r 1)))))
    (values spec-tbl slot->id)))

(def (c4-lazy-handle-create stratum-proto
                            (n-layers : :fixnum)
                            (n-experts : :fixnum)
                            (expert-bytes : :integer)
                            (usable-bytes : :integer)
                            (floor-bytes : :integer)
                            (cooldown-epochs : :fixnum))
  => c4-lazy-handle
  (let* ((load-specs   (:- (.call stratum-proto .load-plan) :list))
         (unload-specs (:- (.call stratum-proto .unload-plan) :list))
         (n-dyn        (length unload-specs)))
    (when (fx> n-dyn 255)
      (error "C4 prototype dynamic-strata exceeds 255 rank slots" n-dyn))
    (let ((ctx (lazy-overclock-create
                 n-layers n-experts expert-bytes usable-bytes floor-bytes cooldown-epochs)))
      (unless ctx
        (error "lazy-overclock-create failed" n-layers n-experts usable-bytes floor-bytes))
      (let-values (((stbl slot->id)
                    (%index-stratum-specs!
                      load-specs unload-specs
                      (lambda (l e r) (lazy-set-c4-rank! ctx l e r)))))
        (expert-mixin-chain-attach!
          (make-c4-lazy-handle ctx #f stbl slot->id
                               (map car load-specs) (map car unload-specs))
          stratum-proto)))))

(def (c4-lazy-handle-create-from-desc (desc : headroom-overclock-desc)
                                      stratum-proto
                                      (n-layers : :fixnum)
                                      (n-experts : :fixnum)
                                      (expert-bytes : :integer))
  => c4-lazy-handle
  (let* ((d   (validate-headroom-overclock-desc! desc))
         (mib 1048576))
    (c4-lazy-handle-create
      stratum-proto n-layers n-experts expert-bytes
      (* (headroom-overclock-desc-usable-mib d) mib)
      (* (headroom-overclock-desc-floor-mib d) mib)
      (headroom-overclock-desc-cooldown-epochs d))))

(def (%model-gguf-index model)
  (let ((p (c-kont-model-loaded-path model)))
    (and (string? p) (gguf-index-model-extents p))))

;; Measure true emergent physical floor directly from live loaded model & GGUF index.
(def (c4-model-physical-floor-report model
                                     (rolling-window-layers : :fixnum := 0)
                                     (active-batch-cap : :fixnum := 1))
  (let ((gidx (%model-gguf-index model)))
    (lazy-model-physical-floor-report
      gidx
      (c-kont-model-n-layers model)
      (c-kont-model-hidden-dim model)
      (c-kont-model-vocab-size model)
      (c-kont-model-n-routed-experts model)
      (c-kont-model-kv-block-bytes model)
      (c-kont-model-mmap-bytes model)
      rolling-window-layers
      active-batch-cap)))

;; Lower ANY native `ResidencyStratum.` prototype diamond directly onto a live model
;; with pure-Scheme GGUF 3-segment `(gate, up, down)` extent binding.
(def (c4-model-lazy-attach-stratum! model
                                    stratum-proto
                                    (usable-bytes : :integer)
                                    (rolling-window-layers : :fixnum := 0)
                                    (active-batch-cap : :fixnum := 1)
                                    (cooldown-epochs : :fixnum := 2))
  => c4-lazy-handle
  (let* ((load-specs   (:- (.call stratum-proto .load-plan) :list))
         (unload-specs (:- (.call stratum-proto .unload-plan) :list))
         (gidx         (%model-gguf-index model))
         (ctx          (lazy-model-attach-ctx
                         gidx
                         (c-kont-model-n-layers model)
                         (c-kont-model-hidden-dim model)
                         (c-kont-model-vocab-size model)
                         (c-kont-model-n-routed-experts model)
                         (c-kont-model-n-experts-per-tok model)
                         (c-kont-model-kv-block-bytes model)
                         (c-kont-model-mmap-bytes model)
                         usable-bytes
                         rolling-window-layers
                         active-batch-cap
                         cooldown-epochs)))
    (unless ctx
      (error "lazy-model-attach-ctx failed" usable-bytes rolling-window-layers))
    (%register-attached-ctx! model ctx)
    (let-values (((stbl slot->id)
                  (%index-stratum-specs!
                    load-specs unload-specs
                    (lambda (l e r) (lazy-set-c4-rank! ctx l e r)))))
      (expert-mixin-chain-attach!
        (make-c4-lazy-handle ctx model stbl slot->id
                             (map car load-specs) (map car unload-specs))
        stratum-proto))))

(def (%lookup-spec (h : c4-lazy-handle) (id : :symbol))
  (let ((sp (hash-get (c4-lazy-handle-spec-tbl h) id)))
    (unless sp (error "Unknown C4 residency stratum ID" id))
    sp))

(def (c4-lazy-handle-has-node? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (if (hash-get (c4-lazy-handle-spec-tbl h) id) #t #f))

(def (c4-lazy-handle-load-node! (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (hash-get (c4-lazy-handle-spec-tbl h) id)))
    (and sp (fx= (lazy-load-expert! (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)) 1))))

(def (c4-lazy-handle-destroy! (h : c4-lazy-handle)) => :void
  (when (c4-lazy-handle-model h)
    (%unregister-attached-ctx! (c4-lazy-handle-model h)))
  (when (c4-lazy-handle-ctx h)
    (lazy-overclock-destroy! (c4-lazy-handle-ctx h)))
  (void))

(def (c4-lazy-handle-bootstrap-floor! (h : c4-lazy-handle)) => :fixnum
  (let ((ctx (c4-lazy-handle-ctx h))
        (loaded 0))
    (for-each
      (lambda (id)
        (let ((sp (%lookup-spec h id)))
          (when (list-ref sp 3)
            (when (fx= (lazy-load-expert! ctx (list-ref sp 1) (list-ref sp 2)) 1)
              (set! loaded (fx+ loaded 1))))))
      (c4-lazy-handle-load-order h))
    loaded))

(def (c4-lazy-handle-load-stratum! (h : c4-lazy-handle) target-stratum-proto) => :list
  (let ((ctx    (c4-lazy-handle-ctx h))
        (specs  (:- (.call target-stratum-proto .load-plan) :list))
        (loaded '()))
    (for-each
      (lambda (sp)
        (when (fx= (lazy-load-expert! ctx (list-ref sp 1) (list-ref sp 2)) 1)
          (set! loaded (cons (list-ref sp 0) loaded))))
      specs)
    (reverse loaded)))

(def (c4-lazy-handle-pin! (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (fx= (:- (lazy-pin-expert! (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)) :fixnum) 1)))

(def (c4-lazy-handle-unpin! (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (fx= (:- (lazy-unpin-expert! (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)) :fixnum) 1)))

(def (c4-lazy-handle-alloc-overclock! (h : c4-lazy-handle) (lane : :fixnum) (delta : :integer)) => :boolean
  (fx= (:- (lazy-alloc-overclock! (c4-lazy-handle-ctx h) lane delta) :fixnum) 1))

(def (c4-lazy-handle-shed-overclock! (h : c4-lazy-handle) (target : :integer)) => :integer
  (:- (lazy-shed-overclock! (c4-lazy-handle-ctx h) target) :integer))

(def (c4-lazy-handle-advance-epoch! (h : c4-lazy-handle)) => :integer
  (:- (lazy-advance-epoch! (c4-lazy-handle-ctx h)) :integer))

(def (c4-lazy-handle-begin-drain! (h : c4-lazy-handle) (emergency-crit? : :boolean := #f))
  (let ((packed (lazy-begin-drain-c4-packed! (c4-lazy-handle-ctx h) (if emergency-crit? 1 0))))
    (if (< packed 0)
      #f
      (let ((coord (cons (arithmetic-shift packed -32) (bitwise-and packed #xFFFFFFFF))))
        (or (hash-get (c4-lazy-handle-slot->id h) coord) coord)))))

(def (c4-lazy-handle-complete-drain! (h : c4-lazy-handle) id
                                     (cpu-ep : :integer) (gpu-ep : :integer)
                                     (min-pk : :integer := +lazy-no-parked-epoch+)
                                     (export-to-warm? : :boolean := #f)) => :boolean
  (let-values (((layer expert)
                (if (pair? id)
                  (values (car id) (cdr id))
                  (let ((sp (%lookup-spec h id)))
                    (values (list-ref sp 1) (list-ref sp 2))))))
    (fx= (:- (lazy-complete-drain-qsbr!
               (c4-lazy-handle-ctx h) layer expert
               cpu-ep gpu-ep min-pk (if export-to-warm? 1 0))
             :fixnum)
         1)))

(def (%slot-word (h : c4-lazy-handle) (id : :symbol))
  (let ((sp (%lookup-spec h id)))
    (lazy-slot-word (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2))))

(def (c4-lazy-handle-node-state (h : c4-lazy-handle) (id : :symbol)) => :fixnum
  (:- (lazy-word-state (%slot-word h id)) :fixnum))

(def (c4-lazy-handle-node-rank (h : c4-lazy-handle) (id : :symbol)) => :fixnum
  (:- (lazy-word-c4-rank (%slot-word h id)) :fixnum))

(def (c4-lazy-handle-node-coords (h : c4-lazy-handle) (id : :symbol))
  (let ((sp (%lookup-spec h id)))
    (cons (list-ref sp 1) (list-ref sp 2))))

(def (c4-lazy-handle-node-floor? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (if (list-ref sp 3) #t #f)))

(def (c4-lazy-handle-mmap-offset (h : c4-lazy-handle) (id : :symbol)) => :integer
  (let ((sp (%lookup-spec h id)))
    (:- (lazy-model-slot-mmap-offset (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)) :integer)))

(def (c4-lazy-handle-segment-count (h : c4-lazy-handle) (id : :symbol)) => :fixnum
  (let ((sp (%lookup-spec h id)))
    (lazy-model-slot-segment-count (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2))))

(def (c4-lazy-handle-segment-offset (h : c4-lazy-handle) (id : :symbol) (seg : :fixnum)) => :integer
  (let ((sp (%lookup-spec h id)))
    (:- (lazy-model-slot-segment-offset (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2) seg) :integer)))

(def (c4-lazy-handle-segment-len (h : c4-lazy-handle) (id : :symbol) (seg : :fixnum)) => :integer
  (let ((sp (%lookup-spec h id)))
    (:- (lazy-model-slot-segment-len (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2) seg) :integer)))

(def (c4-lazy-handle-resident-mmap-bytes (h : c4-lazy-handle)) => :integer
  (:- (lazy-model-resident-mmap-bytes (c4-lazy-handle-ctx h)) :integer))

(def (c4-lazy-handle-slot-hits (h : c4-lazy-handle) (id : :symbol)) => :integer
  (let ((sp (%lookup-spec h id)))
    (:- (lazy-model-slot-hits (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)) :integer)))

(def (c4-lazy-handle-in-hot-pool? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (lazy-model-slot-in-hot-pool? (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2))))

(def (c4-lazy-handle-sync-hot-pool! (h : c4-lazy-handle)) => :fixnum
  (lazy-model-sync-hot-pool! (c4-lazy-handle-ctx h)))

(def (c4-lazy-handle-verify-hot-pool-0ulp? (h : c4-lazy-handle)) => :boolean
  (lazy-model-verify-hot-pool-0ulp? (c4-lazy-handle-ctx h)))

(def (c4-lazy-handle-expert-slab-bytes (h : c4-lazy-handle) (id : :symbol)) => :integer
  (let ((sp (%lookup-spec h id)))
    (:- (lazy-model-expert-slab-bytes (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)) :integer)))

(def (c4-lazy-handle-export-expert-to-addr! (h : c4-lazy-handle) (id : :symbol)
                                            (dst-addr : :integer) (dst-cap : :integer))
  (let ((sp (%lookup-spec h id)))
    (if (or (<= dst-addr 0) (<= dst-cap 0))
      (values 0 0)
      (let-values (((buf len dg)
                    (lazy-model-export-slab-u8 (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2))))
        (if (and (u8vector? buf) (> len 0) (<= len dst-cap)
                 (fx= (still-arena-copy-u8 dst-addr 0 buf 0 len 0) 1))
          (values len dg)
          (values 0 0))))))

(def (c4-lazy-handle-import-expert-from-addr! (h : c4-lazy-handle) (id : :symbol)
                                              (src-addr : :integer) (src-len : :integer)
                                              (expected-digest : :integer))
  => :fixnum
  (let ((sp (%lookup-spec h id)))
    (if (or (<= src-addr 0) (<= src-len 0))
      0
      (let ((buf (make-u8vector src-len 0)))
        (if (fx= (still-arena-copy-u8 src-addr 0 buf 0 src-len 1) 1)
          (lazy-model-import-slab-u8!
            (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2) buf src-len expected-digest)
          0)))))

(def (c4-lazy-handle-export-expert-slab-u8 (h : c4-lazy-handle) (id : :symbol))
  (let ((sp (%lookup-spec h id)))
    (lazy-model-export-slab-u8 (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2))))

(def (c4-lazy-handle-import-expert-slab-u8! (h : c4-lazy-handle) (id : :symbol)
                                            (src-u8 : :u8vector)
                                            (src-len : :integer)
                                            (expected-digest : :integer))
  => :fixnum
  (let ((sp (%lookup-spec h id)))
    (lazy-model-import-slab-u8!
      (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2) src-u8 src-len expected-digest)))

(def (c4-lazy-handle-current-proto (h : c4-lazy-handle))
  (let ((ch (expert-mixin-chain-lookup h)))
    (and ch (expert-mixin-chain-proto ch))))

(def (c4-lazy-handle-mix-expert! (h : c4-lazy-handle) (id : :symbol)
                                 (layer : :fixnum) (expert : :fixnum)
                                 (digest : :string := "dynamic"))
  (let ((ch (expert-mixin-chain-lookup h)))
    (if (not ch)
      (values 'no-chain #f)
      (let-values (((st proto) (expert-mixin-chain-mix! ch id layer expert digest (c4-lazy-handle-ctx h))))
        (when (eq? st 'mixed)
          (hash-put! (c4-lazy-handle-spec-tbl h) id (list id layer expert #f digest))
          (hash-put! (c4-lazy-handle-slot->id h) (cons layer expert) id)
          (set! (c4-lazy-handle-load-order h) (expert-mixin-chain-load-ids ch))
          (set! (c4-lazy-handle-unload-order h) (expert-mixin-chain-unload-ids ch))
          (lazy-load-expert! (c4-lazy-handle-ctx h) layer expert))
        (values st proto)))))

(def (c4-lazy-handle-remove-mix-expert! (h : c4-lazy-handle) (id : :symbol))
  (let ((ch (expert-mixin-chain-lookup h)))
    (if (not ch)
      (values 'no-chain #f)
      (let-values (((st removed _proto) (expert-mixin-chain-remove-mix! ch id (c4-lazy-handle-ctx h))))
        (when (eq? st 'removed)
          (set! (c4-lazy-handle-load-order h) (expert-mixin-chain-load-ids ch))
          (set! (c4-lazy-handle-unload-order h) (expert-mixin-chain-unload-ids ch)))
        (values st removed)))))

(def (c4-lazy-handle-pop-weakest-expert! (h : c4-lazy-handle))
  (let ((ch (expert-mixin-chain-lookup h)))
    (if (not ch)
      (values 'no-chain #f)
      (let-values (((st removed _proto) (expert-mixin-chain-pop-weakest-unpinned! ch (c4-lazy-handle-ctx h))))
        (when (eq? st 'removed)
          (set! (c4-lazy-handle-load-order h) (expert-mixin-chain-load-ids ch))
          (set! (c4-lazy-handle-unload-order h) (expert-mixin-chain-unload-ids ch)))
        (values st removed)))))

(def (c4-lazy-handle-hot-reload-expert! (h : c4-lazy-handle) (id : :symbol)
                                        (new-u8 : :u8vector)
                                        (new-len : :integer)
                                        (expected-digest : :integer)
                                        (evict-c4-weak? : :boolean := #t))
  (let ((sp (%lookup-spec h id)))
    (lazy-model-hot-reload-expert-slab!
      (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)
      new-u8 new-len expected-digest evict-c4-weak?)))

(def (c4-lazy-handle-expert-reload-gen (h : c4-lazy-handle) (id : :symbol)) => :integer
  (let ((sp (%lookup-spec h id)))
    (lazy-model-expert-reload-gen (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2))))

(def (c4-lazy-handle-hot-slab-metal-nocopy? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let* ((sp  (%lookup-spec h id))
         (ctx (c4-lazy-handle-ctx h))
         (l   (list-ref sp 1))
         (e   (list-ref sp 2)))
    (if (not (lazy-model-slot-in-hot-pool? ctx l e))
      #f
      (let ((slen (lazy-model-expert-slab-bytes ctx l e)))
        (if (<= slen 0)
          #f
          (if (fx= (c-kont-backend-available "metal") 1)
            (let* ((aligned (* (quotient (+ slen 16383) 16384) 16384))
                   (bid     (c-kont-mtl-cap-buf-alloc aligned)))
              (if (fx>= bid 0)
                (begin (c-kont-mtl-cap-release 1 bid) #t)
                #f))
            #t))))))

(def (c4-lazy-handle-set-cooldown-epochs! (h : c4-lazy-handle) (new-cd : :integer)) => :integer
  (:- (lazy-set-cooldown-epochs! (c4-lazy-handle-ctx h) (max 1 new-cd)) :integer))

(def (c4-lazy-handle-cooldown-epochs (h : c4-lazy-handle)) => :integer
  (:- (lazy-get-cooldown-epochs (c4-lazy-handle-ctx h)) :integer))

(def (c4-lazy-handle-oc-lane-bytes (h : c4-lazy-handle) (lane : :fixnum)) => :integer
  (if (or (fx< lane 0) (fx>= lane +oc-max-lanes+))
    0
    (:- (lazy-overclock-stat-field (c4-lazy-handle-ctx h) (fx+ 100 lane)) :integer)))

(def (c4-lazy-handle-active-oc-lanes (h : c4-lazy-handle)) => :fixnum
  (:- (lazy-overclock-stat-field (c4-lazy-handle-ctx h) 35) :fixnum))

(def (c4-lazy-handle-telemetry (h : c4-lazy-handle))
  (let ((sf (lambda (fid) (lazy-overclock-stat-field (c4-lazy-handle-ctx h) fid))))
    (hash ("usable_bytes"          (sf 0))  ("floor_bytes"           (sf 1))
          ("headroom_cap_bytes"    (sf 2))  ("hot_expert_bytes"      (sf 3))
          ("overclock_total_bytes" (sf 4))  ("oc_amx_pretrans_bytes" (sf 5))
          ("oc_spec_tree_bytes"    (sf 6))  ("oc_cow_prefix_bytes"   (sf 7))
          ("oc_lookahead_bytes"    (sf 8))  ("free_headroom_bytes"   (sf 9))
          ("hot_slots"             (sf 10)) ("pinned_slots"          (sf 11))
          ("draining_slots"        (sf 12)) ("exported_warm_slots"   (sf 13))
          ("epoch_clock"           (sf 14)) ("lazy_loads"            (sf 15))
          ("warm_rehydrates"       (sf 16)) ("dynamic_unloads"       (sf 17))
          ("exports_to_warm"       (sf 18)) ("hysteresis_skips"      (sf 19))
          ("qsbr_deferred"         (sf 20)) ("oc_shed_events"        (sf 21))
          ("oc_shed_bytes"         (sf 22)) ("advised_dontneed_bytes" (sf 23))
          ("reclaimable_mmap_bytes" (sf 24)) ("gpu_fence_epoch"      (sf 25))
          ("gpu_zero_copy_moe_bytes" (sf 26)) ("gpu_copied_moe_bytes" (sf 27))
          ("gpu_wave_retires"      (sf 28)) ("hot_pool_slots"        (sf 29))
          ("hot_pool_bytes"        (sf 30)) ("hot_pool_promotions"   (sf 31))
          ("hot_pool_evictions"    (sf 32)) ("hot_pool_cap_slots"    (sf 33))
          ("hot_pool_dispatch_hits" (sf 34)) ("active_oc_lanes"      (sf 35)))))

(def (c4-lazy-handle-actuator-plan (h : c4-lazy-handle)
                                   (per-expert-bytes : :integer := 4194304)
                                   (kv-slab-bytes : :integer := 131072))
  => overclock-actuator-plan
  (let* ((tel   (c4-lazy-handle-telemetry h))
         (mib   1048576)
         (u-mib (max 1 (quotient (hash-get tel "usable_bytes") mib)))
         (f-mib (max 1 (min u-mib (quotient (+ (hash-get tel "floor_bytes") (- mib 1)) mib))))
         (h-mib (max 0 (- u-mib f-mib)))
         (desc  (make-headroom-overclock-desc
                  'live-overclock
                  (:- u-mib :fixnum) (:- f-mib :fixnum) (:- h-mib :fixnum)
                  (:- (quotient (hash-get tel "hot_expert_bytes") mib) :fixnum)
                  (:- (quotient (hash-get tel "oc_amx_pretrans_bytes") mib) :fixnum)
                  (:- (quotient (hash-get tel "oc_spec_tree_bytes") mib) :fixnum)
                  (:- (quotient (hash-get tel "oc_cow_prefix_bytes") mib) :fixnum)
                  (:- (quotient (hash-get tel "oc_lookahead_bytes") mib) :fixnum)
                  1 0)))
    (derive-overclock-actuator-plan desc per-expert-bytes kv-slab-bytes)))

;;; =========================================================================
;;; 2. C4 Precedence JSON Exporter & Rehydrator
;;; =========================================================================

(def (c4-lazy-exporter-export-manifest! (h : c4-lazy-handle)
                                        (dir : :string)
                                        (filename : :string := "c4-residency-manifest.json"))
  => :string
  (let* ((ordered-ids (append (c4-lazy-handle-unload-order h)
                              (filter (lambda (id) (list-ref (%lookup-spec h id) 3))
                                      (c4-lazy-handle-load-order h))))
         (entries
          (map (lambda (id)
                 (let* ((sp (%lookup-spec h id))
                        (w  (%slot-word h id)))
                   (hash ("id"      (%id->str id))
                         ("layer"   (list-ref sp 1))
                         ("expert"  (list-ref sp 2))
                         ("floor"   (list-ref sp 3))
                         ("c4_rank" (lazy-word-c4-rank w))
                         ("state"   (lazy-word-state w))
                         ("epoch"   (lazy-word-epoch w))
                         ("digest"  (list-ref sp 4)))))
               ordered-ids)))
    (c4-manifest-write! (c4-lazy-handle-load-order h)
                        (c4-lazy-handle-unload-order h)
                        (c4-lazy-handle-telemetry h)
                        entries dir filename)))

(def (c4-lazy-exporter-rehydrate-manifest! (h : c4-lazy-handle)
                                           (manifest-path : :string))
  => :list
  (let ((ctx        (c4-lazy-handle-ctx h))
        (digests    (c4-manifest-read-digests manifest-path))
        (rehydrated '()))
    (for-each
      (lambda (id)
        (let* ((sp  (%lookup-spec h id))
               (exp (hash-get digests id)))
          (when exp
            (unless (string=? exp (list-ref sp 4))
              (error "0-ULP digest mismatch during C4 manifest rehydration" id exp (list-ref sp 4)))
            (when (fx= (lazy-load-expert! ctx (list-ref sp 1) (list-ref sp 2)) 1)
              (set! rehydrated (cons id rehydrated))))))
      (c4-lazy-handle-load-order h))
    (reverse rehydrated)))

;;; =========================================================================
;;; 3. First-Class Self-Bound Prototype Objects
;;; =========================================================================

(.def (LazyLoaderProto. self [])
  handle: #f
  stratum: ResidencyStratum.
  .load-order:       (lambda () (c4-lazy-handle-load-order (.@ self handle)))
  .unload-order:     (lambda () (c4-lazy-handle-unload-order (.@ self handle)))
  .bootstrap-floor!: (lambda () (c4-lazy-handle-bootstrap-floor! (.@ self handle)))
  .load-stratum!:    (lambda (target-proto) (c4-lazy-handle-load-stratum! (.@ self handle) target-proto))
  .pin!:             (lambda (id) (c4-lazy-handle-pin! (.@ self handle) id))
  .unpin!:           (lambda (id) (c4-lazy-handle-unpin! (.@ self handle) id))
  .alloc-overclock!: (lambda (lane delta) (c4-lazy-handle-alloc-overclock! (.@ self handle) lane delta))
  .shed-overclock!:  (lambda (target) (c4-lazy-handle-shed-overclock! (.@ self handle) target))
  .advance-epoch!:   (lambda () (c4-lazy-handle-advance-epoch! (.@ self handle)))
  .begin-drain!:     (lambda (crit?) (c4-lazy-handle-begin-drain! (.@ self handle) crit?))
  .complete-drain!:  (lambda (id cpu-ep gpu-ep min-pk to-warm?)
                       (c4-lazy-handle-complete-drain! (.@ self handle) id cpu-ep gpu-ep min-pk to-warm?))
  .node-state:       (lambda (id) (c4-lazy-handle-node-state (.@ self handle) id))
  .node-rank:        (lambda (id) (c4-lazy-handle-node-rank (.@ self handle) id))
  .mmap-offset:              (lambda (id) (c4-lazy-handle-mmap-offset (.@ self handle) id))
  .segment-count:            (lambda (id) (c4-lazy-handle-segment-count (.@ self handle) id))
  .segment-offset:           (lambda (id seg) (c4-lazy-handle-segment-offset (.@ self handle) id seg))
  .segment-len:              (lambda (id seg) (c4-lazy-handle-segment-len (.@ self handle) id seg))
  .resident-mmap-bytes:      (lambda () (c4-lazy-handle-resident-mmap-bytes (.@ self handle)))
  .slot-hits:                (lambda (id) (c4-lazy-handle-slot-hits (.@ self handle) id))
  .hot-pool-resident?:       (lambda (id) (c4-lazy-handle-in-hot-pool? (.@ self handle) id))
  .sync-overclock-actuators!: (lambda () (c4-lazy-handle-sync-hot-pool! (.@ self handle)))
  .verify-hot-pool-0ulp:     (lambda () (c4-lazy-handle-verify-hot-pool-0ulp? (.@ self handle)))
  .hot-reload-expert!:       (lambda (id new-u8 new-len expected-digest)
                               (c4-lazy-handle-hot-reload-expert! (.@ self handle) id new-u8 new-len expected-digest))
  .expert-reload-gen:        (lambda (id) (c4-lazy-handle-expert-reload-gen (.@ self handle) id))
  .mix-expert!:              (lambda (id layer expert (digest "dynamic"))
                               (c4-lazy-handle-mix-expert! (.@ self handle) id layer expert digest))
  .remove-mix-expert!:       (lambda (id) (c4-lazy-handle-remove-mix-expert! (.@ self handle) id))
  .pop-weakest-expert!:      (lambda () (c4-lazy-handle-pop-weakest-expert! (.@ self handle)))
  .current-proto:            (lambda () (c4-lazy-handle-current-proto (.@ self handle)))
  .telemetry:                (lambda () (c4-lazy-handle-telemetry (.@ self handle)))
  .actuator-plan:    (lambda (per-exp-bytes kv-slab-bytes)
                       (c4-lazy-handle-actuator-plan (.@ self handle) per-exp-bytes kv-slab-bytes))
  .destroy!:         (lambda () (c4-lazy-handle-destroy! (.@ self handle))))

(.def (LazyExporterProto. self [LazyLoaderProto.])
  .export-manifest!:    (lambda (dir (fname "c4-residency-manifest.json"))
                          (c4-lazy-exporter-export-manifest! (.@ self handle) dir fname))
  .rehydrate-manifest!: (lambda (mpath)
                          (c4-lazy-exporter-rehydrate-manifest! (.@ self handle) mpath)))

(.def (HeadroomGovernorProto. self [LazyExporterProto.])
  soft-pct: 78
  hard-pct: 90
  crit-pct: 96
  overclock-policy: MoeHeadroomOverclockPolicy.
  .reconcile-pressure!:
    (lambda (cpu-ep (gpu-ep #f) (min-pk +lazy-no-parked-epoch+))
      (let* ((h          (.@ self handle))
             (tel        (c4-lazy-handle-telemetry h))
             (eff-gpu-ep (if (and gpu-ep (>= gpu-ep 0)) gpu-ep (hash-get tel "gpu_fence_epoch")))
             (usable     (hash-get tel "usable_bytes"))
             (floor      (hash-get tel "floor_bytes"))
             (hot        (hash-get tel "hot_expert_bytes"))
             (oc         (hash-get tel "overclock_total_bytes"))
             (used       (+ floor hot oc))
             (soft-b     (quotient (* usable (:- (.@ self soft-pct) :fixnum)) 100))
             (hard-b     (quotient (* usable (:- (.@ self hard-pct) :fixnum)) 100))
             (crit-b     (quotient (* usable (:- (.@ self crit-pct) :fixnum)) 100))
             (pol        (.@ self overclock-policy))
             (added      0)
             (shed       0)
             (drained    '())
             (action     'steady))
        (cond
         ((>= used hard-b)
          (set! action (if (>= used crit-b) 'crit-shed 'pressure-shed))
          (let ((excess (max 1 (- used soft-b))))
            (set! shed (c4-lazy-handle-shed-overclock! h excess)))
          (let drain-lp ()
            (let* ((t2    (c4-lazy-handle-telemetry h))
                   (u2    (+ (hash-get t2 "floor_bytes")
                             (hash-get t2 "hot_expert_bytes")
                             (hash-get t2 "overclock_total_bytes"))))
              (when (> u2 soft-b)
                (let ((vid (c4-lazy-handle-begin-drain! h (>= used crit-b))))
                  (when vid
                    (when (c4-lazy-handle-complete-drain! h vid cpu-ep eff-gpu-ep min-pk #f)
                      (set! drained (cons vid drained))
                      (drain-lp))))))))
         ((< used soft-b)
          (let* ((room   (- soft-b used))
                 (shares (list (cons +oc-lane-amx-pretrans+ (:- (.@ pol amx-pretrans-pct) :fixnum))
                               (cons +oc-lane-spec-tree+    (:- (.@ pol spec-tree-pct) :fixnum))
                               (cons +oc-lane-cow-prefix+   (:- (.@ pol cow-prefix-pct) :fixnum))
                               (cons +oc-lane-lookahead+    (:- (.@ pol lookahead-ring-pct) :fixnum)))))
            (for-each
              (lambda (s)
                (let ((delta (quotient (* room (cdr s)) 100)))
                  (when (and (> delta 0)
                             (c4-lazy-handle-alloc-overclock! h (car s) delta))
                    (set! added (+ added delta)))))
              shares)
            (when (> added 0)
              (set! action 'overclock-scaled-up)))))
        (let* ((sync-n (c4-lazy-handle-sync-hot-pool! h))
               (t-end  (c4-lazy-handle-telemetry h))
               (u-end  (+ (hash-get t-end "floor_bytes")
                          (hash-get t-end "hot_expert_bytes")
                          (hash-get t-end "overclock_total_bytes"))))
          (hash ("action"                  action)
                ("os_mincore_bytes"        (c4-lazy-handle-resident-mmap-bytes h))
                ("gpu_fence_epoch"         (hash-get t-end "gpu_fence_epoch"))
                ("gpu_zero_copy_moe_bytes" (hash-get t-end "gpu_zero_copy_moe_bytes"))
                ("hot_pool_sync_actions"   sync-n)
                ("hot_pool_slots"          (hash-get t-end "hot_pool_slots"))
                ("hot_pool_bytes"          (hash-get t-end "hot_pool_bytes"))
                ("overclock_added_bytes"   added)
                ("shed_bytes"              shed)
                ("drained_ids"             (reverse drained))
                ("used_after_bytes"        u-end))))))

(def (make-lazy-loader-proto stratum-proto
                             (n-layers : :fixnum)
                             (n-experts : :fixnum)
                             (expert-bytes : :integer)
                             (usable-bytes : :integer)
                             (floor-bytes : :integer)
                             (cooldown-epochs : :fixnum))
  (let ((h (c4-lazy-handle-create
             stratum-proto n-layers n-experts expert-bytes
             usable-bytes floor-bytes cooldown-epochs)))
    (.mix (.o stratum: stratum-proto handle: h) LazyExporterProto.)))

(def (make-model-lazy-loader-proto model
                                   stratum-proto
                                   (usable-bytes : :integer)
                                   (rolling-window-layers : :fixnum := 0)
                                   (active-batch-cap : :fixnum := 1)
                                   (cooldown-epochs : :fixnum := 2))
  (let ((h (c4-model-lazy-attach-stratum!
             model stratum-proto usable-bytes
             rolling-window-layers active-batch-cap cooldown-epochs)))
    (.mix (.o stratum: stratum-proto handle: h) LazyExporterProto.)))

(def (make-model-headroom-governor-proto model
                                         stratum-proto
                                         (usable-bytes : :integer)
                                         (rolling-window-layers : :fixnum := 0)
                                         (active-batch-cap : :fixnum := 1)
                                         (cooldown-epochs : :fixnum := 2))
  (let ((h (c4-model-lazy-attach-stratum!
             model stratum-proto usable-bytes
             rolling-window-layers active-batch-cap cooldown-epochs)))
    (.mix (.o stratum: stratum-proto handle: h) HeadroomGovernorProto.)))
