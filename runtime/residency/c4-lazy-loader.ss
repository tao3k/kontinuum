;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0074 (Phase 16): Pure Native Prototype-Object C4 Lazy Expert Loader,
;;; Dynamic Unloader & Precedence Exporter (`server/c4-lazy-expert-loader.ss`).
;;;
;;; Built 100% directly on Gerbil's native `:clan/poo/object` prototype system
;;; (ZERO modified C4, ZERO external DAG tables, ZERO manual `c4-linearize*`!):
;;;   - Multi-parent prototype inheritance `(.def (Leaf. @ [BranchA. BranchB.]) ...)`
;;;     executes unmodified C4 linearization & diamond deduplication automatically.
;;;   - `=>` slot refinement over `ResidencyStratum.` lazily folds exact:
;;;       * `.load-plan`   (`AnchorFloor` first, shared diamond parents once before children)
;;;       * `.unload-plan` (children strictly before shared parents, NEVER touching floor)
;;;   - `LazyLoaderProto.` and `LazyExporterProto.` lower Plane-2 prototype graphs
;;;     once into Plane-3 CBMC-verified C11 `<stdatomic.h>` `kont_lazy_overclock_t`
;;;     & live physical `mmap` (`F_RDADVISE` / `MADV_WILLNEED` / `MADV_DONTNEED`).
;;;   - Export & rehydration use built-in `:std/encoding/json` + `path-expand`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :std/encoding/json
        :tao3k/kontinuum/csrc/ffi-engine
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
        ;; Re-exported native C4 Residency Stratum prototype combinators
        ResidencyStratum.
        stratum-append-floor
        stratum-prepend-dynamic
        ;; Plane-2 Native Self-Bound Lazy Loader, Exporter & Closed-Loop Governor Prototypes
        LazyLoaderProto.
        LazyExporterProto.
        HeadroomGovernorProto.
        make-lazy-loader-proto
        make-model-lazy-loader-proto
        make-model-headroom-governor-proto
        ;; Plane-3 Lowered Execution Handle & Fast-Path Operations
        c4-lazy-handle
        c4-lazy-handle?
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

(def %c4-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%id->str id)
  (if (symbol? id) (symbol->string id) (object->string id)))

;;; =========================================================================
;;; 1. Plane-3 Lowered C11 Handle (Supports Standalone & Live Physical-mmap Model)
;;; =========================================================================

(defstruct c4-lazy-handle
  (ctx                         ;; Standalone `kont_lazy_overclock_t*` OR `#f` when model-attached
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
    ;; Strictly descending C4 ranks across `.unload-plan`: leaf child > shared parent > 0 (floor).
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
    (let ((ctx (c-kont-lazy-overclock-create
                 n-layers n-experts expert-bytes usable-bytes floor-bytes cooldown-epochs)))
      (unless ctx
        (error "kont_lazy_overclock_create failed" n-layers n-experts usable-bytes floor-bytes))
      (let-values (((stbl slot->id)
                    (%index-stratum-specs!
                      load-specs unload-specs
                      (lambda (l e r) (c-kont-lazy-set-c4-rank ctx l e r)))))
        (make-c4-lazy-handle ctx #f stbl slot->id
                             (map car load-specs) (map car unload-specs))))))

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

;; Measure true emergent physical floor directly from live loaded C11 `kont_model_t*`.
(def (c4-model-physical-floor-report model
                                     (rolling-window-layers : :fixnum := 0)
                                     (active-batch-cap : :fixnum := 1))
  (hash ("embed_and_head_bytes"      (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 0))
        ("per_layer_spine_bytes"     (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 1))
        ("total_spine_bytes"         (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 2))
        ("total_routed_expert_bytes" (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 3))
        ("per_expert_bytes"          (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 4))
        ("active_scratch_bytes"      (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 5))
        ("emergent_floor_bytes"      (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 6))
        ("total_layers"              (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 7))
        ("resident_spine_layers"     (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 8))
        ("n_routed_experts"          (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 9))
        ("mmap_backed"               (c-kont-model-physical-floor-field model rolling-window-layers active-batch-cap 10))))

;; Lower ANY native `ResidencyStratum.` prototype diamond directly onto a live `kont_model_t*`
;; with real physical `mmap` (`F_RDADVISE` / `MADV_WILLNEED` / `MADV_DONTNEED`) binding!
(def (c4-model-lazy-attach-stratum! model
                                    stratum-proto
                                    (usable-bytes : :integer)
                                    (rolling-window-layers : :fixnum := 0)
                                    (active-batch-cap : :fixnum := 1)
                                    (cooldown-epochs : :fixnum := 2))
  => c4-lazy-handle
  (let* ((load-specs   (:- (.call stratum-proto .load-plan) :list))
         (unload-specs (:- (.call stratum-proto .unload-plan) :list))
         (rc           (c-kont-model-attach-lazy-overclock
                         model usable-bytes rolling-window-layers active-batch-cap cooldown-epochs)))
    (unless (fx= (:- rc :fixnum) 0)
      (error "kont_model_attach_lazy_overclock failed" usable-bytes rolling-window-layers))
    (let-values (((stbl slot->id)
                  (%index-stratum-specs!
                    load-specs unload-specs
                    (lambda (l e r) (c-kont-model-lazy-set-c4-rank model l e r)))))
      (make-c4-lazy-handle #f model stbl slot->id
                           (map car load-specs) (map car unload-specs)))))

(def (%lookup-spec (h : c4-lazy-handle) (id : :symbol))
  (let ((sp (hash-get (c4-lazy-handle-spec-tbl h) id)))
    (unless sp (error "Unknown C4 residency stratum ID" id))
    sp))

(def (c4-lazy-handle-has-node? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (if (hash-get (c4-lazy-handle-spec-tbl h) id) #t #f))

(def (c4-lazy-handle-load-node! (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (hash-get (c4-lazy-handle-spec-tbl h) id)))
    (and sp (fx= (%c11-load! h (list-ref sp 1) (list-ref sp 2)) 1))))

(def (c4-lazy-handle-destroy! (h : c4-lazy-handle)) => :void
  (cond
   ((c4-lazy-handle-model h) => c-kont-model-detach-lazy-overclock)
   ((c4-lazy-handle-ctx h)   => c-kont-lazy-overclock-destroy))
  (void))

(def (%c11-load! (h : c4-lazy-handle) (l : :fixnum) (e : :fixnum)) => :fixnum
  (:- (if (c4-lazy-handle-model h)
        (c-kont-model-lazy-load-expert (c4-lazy-handle-model h) l e)
        (c-kont-lazy-load-expert (c4-lazy-handle-ctx h) l e))
      :fixnum))

(def (c4-lazy-handle-bootstrap-floor! (h : c4-lazy-handle)) => :fixnum
  (let ((loaded 0))
    (for-each
      (lambda (id)
        (let ((sp (%lookup-spec h id)))
          (when (list-ref sp 3)
            (when (fx= (%c11-load! h (list-ref sp 1) (list-ref sp 2)) 1)
              (set! loaded (fx+ loaded 1))))))
      (c4-lazy-handle-load-order h))
    loaded))

;; Demand-load any `ResidencyStratum.` prototype's exact C4 dependency closure (`AnchorFloor` -> shared parents -> leaf).
(def (c4-lazy-handle-load-stratum! (h : c4-lazy-handle) target-stratum-proto) => :list
  (let ((specs  (:- (.call target-stratum-proto .load-plan) :list))
        (loaded '()))
    (for-each
      (lambda (sp)
        (when (fx= (%c11-load! h (list-ref sp 1) (list-ref sp 2)) 1)
          (set! loaded (cons (list-ref sp 0) loaded))))
      specs)
    (reverse loaded)))

(def (c4-lazy-handle-pin! (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (fx= (:- (if (c4-lazy-handle-model h)
               (c-kont-model-lazy-pin-expert (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2))
               (c-kont-lazy-pin-expert (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)))
             :fixnum)
         1)))

(def (c4-lazy-handle-unpin! (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (fx= (:- (if (c4-lazy-handle-model h)
               (c-kont-model-lazy-unpin-expert (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2))
               (c-kont-lazy-unpin-expert (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)))
             :fixnum)
         1)))

(def (c4-lazy-handle-alloc-overclock! (h : c4-lazy-handle) (lane : :fixnum) (delta : :integer)) => :boolean
  (fx= (:- (if (c4-lazy-handle-model h)
             (c-kont-model-lazy-alloc-overclock (c4-lazy-handle-model h) lane delta)
             (c-kont-lazy-alloc-overclock (c4-lazy-handle-ctx h) lane delta))
           :fixnum)
       1))

(def (c4-lazy-handle-shed-overclock! (h : c4-lazy-handle) (target : :integer)) => :integer
  (:- (if (c4-lazy-handle-model h)
        (c-kont-model-lazy-shed-overclock (c4-lazy-handle-model h) target)
        (c-kont-lazy-shed-overclock (c4-lazy-handle-ctx h) target))
      :integer))

(def (c4-lazy-handle-advance-epoch! (h : c4-lazy-handle)) => :integer
  (:- (if (c4-lazy-handle-model h)
        (c-kont-model-lazy-advance-epoch (c4-lazy-handle-model h))
        (c-kont-lazy-advance-epoch (c4-lazy-handle-ctx h)))
      :integer))

(def (c4-lazy-handle-begin-drain! (h : c4-lazy-handle) (emergency-crit? : :boolean := #f))
  (let ((packed (if (c4-lazy-handle-model h)
                  (c-kont-model-lazy-begin-drain-c4-packed (c4-lazy-handle-model h) (if emergency-crit? 1 0))
                  (c-kont-lazy-begin-drain-c4-packed (c4-lazy-handle-ctx h) (if emergency-crit? 1 0)))))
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
    (fx= (:- (if (c4-lazy-handle-model h)
               (c-kont-model-lazy-complete-drain-qsbr
                 (c4-lazy-handle-model h) layer expert
                 cpu-ep gpu-ep min-pk (if export-to-warm? 1 0))
               (c-kont-lazy-complete-drain-qsbr
                 (c4-lazy-handle-ctx h) layer expert
                 cpu-ep gpu-ep min-pk (if export-to-warm? 1 0)))
             :fixnum)
         1)))

(def (%slot-word (h : c4-lazy-handle) (id : :symbol))
  (let ((sp (%lookup-spec h id)))
    (if (c4-lazy-handle-model h)
      (c-kont-model-lazy-slot-word (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2))
      (c-kont-lazy-slot-word (c4-lazy-handle-ctx h) (list-ref sp 1) (list-ref sp 2)))))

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
    (if (c4-lazy-handle-model h)
      (:- (c-kont-model-lazy-expert-mmap-offset (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)) :integer)
      #xFFFFFFFFFFFFFFFF)))

(def (c4-lazy-handle-segment-count (h : c4-lazy-handle) (id : :symbol)) => :fixnum
  (let ((sp (%lookup-spec h id)))
    (if (c4-lazy-handle-model h)
      (:- (c-kont-model-lazy-expert-segment-count (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)) :fixnum)
      0)))

(def (c4-lazy-handle-segment-offset (h : c4-lazy-handle) (id : :symbol) (seg : :fixnum)) => :integer
  (let ((sp (%lookup-spec h id)))
    (if (c4-lazy-handle-model h)
      (:- (c-kont-model-lazy-expert-segment-offset (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2) seg) :integer)
      #xFFFFFFFFFFFFFFFF)))

(def (c4-lazy-handle-segment-len (h : c4-lazy-handle) (id : :symbol) (seg : :fixnum)) => :integer
  (let ((sp (%lookup-spec h id)))
    (if (c4-lazy-handle-model h)
      (:- (c-kont-model-lazy-expert-segment-len (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2) seg) :integer)
      0)))

(def (c4-lazy-handle-resident-mmap-bytes (h : c4-lazy-handle)) => :integer
  (if (c4-lazy-handle-model h)
    (:- (c-kont-model-lazy-resident-mmap-bytes (c4-lazy-handle-model h)) :integer)
    0))

(def (c4-lazy-handle-slot-hits (h : c4-lazy-handle) (id : :symbol)) => :integer
  (let ((sp (%lookup-spec h id)))
    (if (c4-lazy-handle-model h)
      (:- (c-kont-model-lazy-slot-hits (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)) :integer)
      0)))

(def (c4-lazy-handle-in-hot-pool? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (and (c4-lazy-handle-model h)
         (fx= (:- (c-kont-model-lazy-slot-in-hot-pool (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)) :fixnum)
              1))))

(def (c4-lazy-handle-sync-hot-pool! (h : c4-lazy-handle)) => :fixnum
  (if (c4-lazy-handle-model h)
    (:- (c-kont-model-lazy-sync-hot-pool (c4-lazy-handle-model h)) :fixnum)
    0))

(def (c4-lazy-handle-verify-hot-pool-0ulp? (h : c4-lazy-handle)) => :boolean
  (if (c4-lazy-handle-model h)
    (fx= (:- (c-kont-model-lazy-hot-pool-verify-0ulp (c4-lazy-handle-model h)) :fixnum) 1)
    #t))

(def (c4-lazy-handle-expert-slab-bytes (h : c4-lazy-handle) (id : :symbol)) => :integer
  (let ((sp (%lookup-spec h id)))
    (if (c4-lazy-handle-model h)
      (:- (c-kont-model-lazy-expert-slab-bytes
            (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2))
          :integer)
      0)))

;; Zero-Scheme-copy contiguous `(gate|up|down)` export straight into off-heap memory (e.g. MAP_SHARED SHM).
;; Returns `(values bytes fnv64-digest)` on success, or `(values 0 0)` on failure.
(def (c4-lazy-handle-export-expert-to-addr! (h : c4-lazy-handle) (id : :symbol)
                                            (dst-addr : :integer) (dst-cap : :integer))
  (let ((sp (%lookup-spec h id)))
    (if (not (c4-lazy-handle-model h))
      (values 0 0)
      (let ((out (make-u64vector 2 0)))
        (if (fx= (:- (c-kont-model-lazy-export-expert-to-addr
                       (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)
                       dst-addr dst-cap out)
                     :fixnum)
                 1)
          (values (u64vector-ref out 0) (u64vector-ref out 1))
          (values 0 0))))))

;; Zero-Scheme-copy verified 0-ULP contiguous slab import straight from off-heap memory (e.g. MAP_SHARED SHM).
;; Returns `2` if promoted directly into 16 KiB-aligned Tier-1 AMX hot pool, `1` if verified HOT_RESIDENT, `0` if rejected.
(def (c4-lazy-handle-import-expert-from-addr! (h : c4-lazy-handle) (id : :symbol)
                                              (src-addr : :integer) (src-len : :integer)
                                              (expected-digest : :integer))
  => :fixnum
  (let ((sp (%lookup-spec h id)))
    (if (not (c4-lazy-handle-model h))
      0
      (:- (c-kont-model-lazy-import-expert-from-addr
            (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)
            src-addr src-len expected-digest)
          :fixnum))))

(def (c4-lazy-handle-export-expert-slab-u8 (h : c4-lazy-handle) (id : :symbol))
  (let* ((sp  (%lookup-spec h id))
         (len (c4-lazy-handle-expert-slab-bytes h id)))
    (if (or (not (c4-lazy-handle-model h)) (<= len 0))
      (values #f 0 0)
      (let ((buf (make-u8vector len 0))
            (out (make-u64vector 2 0)))
        (if (fx= (:- (c-kont-model-lazy-export-expert-slab-u8
                       (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2) buf out)
                     :fixnum)
                 1)
          (values buf (u64vector-ref out 0) (u64vector-ref out 1))
          (values #f 0 0))))))

(def (c4-lazy-handle-import-expert-slab-u8! (h : c4-lazy-handle) (id : :symbol)
                                            (src-u8 : :u8vector)
                                            (src-len : :integer)
                                            (expected-digest : :integer))
  => :fixnum
  (let ((sp (%lookup-spec h id)))
    (if (not (c4-lazy-handle-model h))
      0
      (:- (c-kont-model-lazy-import-expert-slab-u8
            (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2)
            src-u8 src-len expected-digest)
          :fixnum))))

(def (c4-lazy-handle-hot-slab-metal-nocopy? (h : c4-lazy-handle) (id : :symbol)) => :boolean
  (let ((sp (%lookup-spec h id)))
    (and (c4-lazy-handle-model h)
         (fx= (:- (c-kont-model-lazy-hot-slab-metal-nocopy-ok
                    (c4-lazy-handle-model h) (list-ref sp 1) (list-ref sp 2))
                  :fixnum)
              1))))

(def (c4-lazy-handle-set-cooldown-epochs! (h : c4-lazy-handle) (new-cd : :integer)) => :integer
  (:- (if (c4-lazy-handle-model h)
        (c-kont-model-lazy-set-cooldown-epochs (c4-lazy-handle-model h) (max 1 new-cd))
        (c-kont-lazy-set-cooldown-epochs (c4-lazy-handle-ctx h) (max 1 new-cd)))
      :integer))

(def (c4-lazy-handle-cooldown-epochs (h : c4-lazy-handle)) => :integer
  (:- (if (c4-lazy-handle-model h)
        (c-kont-model-lazy-get-cooldown-epochs (c4-lazy-handle-model h))
        (c-kont-lazy-get-cooldown-epochs (c4-lazy-handle-ctx h)))
      :integer))

(def (c4-lazy-handle-oc-lane-bytes (h : c4-lazy-handle) (lane : :fixnum)) => :integer
  (if (or (fx< lane 0) (fx>= lane +oc-max-lanes+))
    0
    (let ((fid (fx+ 100 lane)))
      (:- (if (c4-lazy-handle-model h)
            (c-kont-model-lazy-stat-field (c4-lazy-handle-model h) fid)
            (c-kont-lazy-overclock-stat-field (c4-lazy-handle-ctx h) fid))
          :integer))))

(def (c4-lazy-handle-active-oc-lanes (h : c4-lazy-handle)) => :fixnum
  (:- (if (c4-lazy-handle-model h)
        (c-kont-model-lazy-stat-field (c4-lazy-handle-model h) 35)
        (c-kont-lazy-overclock-stat-field (c4-lazy-handle-ctx h) 35))
      :fixnum))

(def (c4-lazy-handle-telemetry (h : c4-lazy-handle))
  (let ((sf (lambda (fid)
              (if (c4-lazy-handle-model h)
                (c-kont-model-lazy-stat-field (c4-lazy-handle-model h) fid)
                (c-kont-lazy-overclock-stat-field (c4-lazy-handle-ctx h) fid)))))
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
;;; 2. C4 Precedence JSON Exporter & Rehydrator (`:std/encoding/json` + `path-expand`)
;;; =========================================================================

(def (c4-lazy-exporter-export-manifest! (h : c4-lazy-handle)
                                        (dir : :string)
                                        (filename : :string := "c4-residency-manifest.json"))
  => :string
  (let* ((manifest-path (path-expand filename dir))
         (ordered-ids   (append (c4-lazy-handle-unload-order h)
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
               ordered-ids))
         (payload
          (hash ("schema"       "kontinuum.c4-lazy-residency.v2")
                ("load_order"   (map %id->str (c4-lazy-handle-load-order h)))
                ("unload_order" (map %id->str (c4-lazy-handle-unload-order h)))
                ("telemetry"    (c4-lazy-handle-telemetry h))
                ("entries"      entries))))
    (call-with-output-file (list path: manifest-path create: 'maybe truncate: #t)
      (lambda (p)
        (display (json->string payload) p)
        (newline p)))
    (:- manifest-path :string)))

(def (c4-lazy-exporter-rehydrate-manifest! (h : c4-lazy-handle)
                                           (manifest-path : :string))
  => :list
  (let* ((raw-str    (call-with-input-file manifest-path (lambda (p) (read-line p #f))))
         (doc        (string->json raw-str %c4-json-read-opts))
         (entries    (hash-get doc "entries"))
         (digests    (make-hash-table))
         (rehydrated '()))
    (for-each
      (lambda (e) (hash-put! digests (string->symbol (hash-get e "id")) (hash-get e "digest")))
      entries)
    (for-each
      (lambda (id)
        (let* ((sp  (%lookup-spec h id))
               (exp (hash-get digests id)))
          (when exp
            (unless (string=? exp (list-ref sp 4))
              (error "0-ULP digest mismatch during C4 manifest rehydration" id exp (list-ref sp 4)))
            (when (fx= (%c11-load! h (list-ref sp 1) (list-ref sp 2)) 1)
              (set! rehydrated (cons id rehydrated))))))
      (c4-lazy-handle-load-order h))
    (reverse rehydrated)))

;;; =========================================================================
;;; 3. First-Class Self-Bound Prototype Objects: `LazyLoaderProto.` & `LazyExporterProto.`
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
  .mmap-offset:         (lambda (id) (c4-lazy-handle-mmap-offset (.@ self handle) id))
  .segment-count:       (lambda (id) (c4-lazy-handle-segment-count (.@ self handle) id))
  .segment-offset:      (lambda (id seg) (c4-lazy-handle-segment-offset (.@ self handle) id seg))
  .segment-len:              (lambda (id seg) (c4-lazy-handle-segment-len (.@ self handle) id seg))
  .resident-mmap-bytes:      (lambda () (c4-lazy-handle-resident-mmap-bytes (.@ self handle)))
  .slot-hits:                (lambda (id) (c4-lazy-handle-slot-hits (.@ self handle) id))
  .hot-pool-resident?:       (lambda (id) (c4-lazy-handle-in-hot-pool? (.@ self handle) id))
  .sync-overclock-actuators!: (lambda () (c4-lazy-handle-sync-hot-pool! (.@ self handle)))
  .verify-hot-pool-0ulp:     (lambda () (c4-lazy-handle-verify-hot-pool-0ulp? (.@ self handle)))
  .telemetry:                (lambda () (c4-lazy-handle-telemetry (.@ self handle)))
  .actuator-plan:    (lambda (per-exp-bytes kv-slab-bytes)
                       (c4-lazy-handle-actuator-plan (.@ self handle) per-exp-bytes kv-slab-bytes))
  .destroy!:         (lambda () (c4-lazy-handle-destroy! (.@ self handle))))

(.def (LazyExporterProto. self [LazyLoaderProto.])
  .export-manifest!:    (lambda (dir (fname "c4-residency-manifest.json"))
                          (c4-lazy-exporter-export-manifest! (.@ self handle) dir fname))
  .rehydrate-manifest!: (lambda (mpath)
                          (c4-lazy-exporter-rehydrate-manifest! (.@ self handle) mpath)))

;; Closed-Loop Native Prototype Governor: observes live C11 budget + OS `mincore()` physical RSS
;; and automatically scales C4 overclock UP when headroom is abundant or sheds overclock + drains
;; cooled non-floor experts via 3-segment `MADV_DONTNEED` when pressure crosses `hard-pct`/`crit-pct`.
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
