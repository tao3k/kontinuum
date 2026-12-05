;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0074: C4-Linearized Modern Lazy Expert Loader, Dynamic Unloader &
;;; Precedence Exporter (`server/c4-lazy-expert-loader.ss`).
;;;
;;; Uses Gerbil's native `:gerbil/runtime/c3` (`c4-linearize*`) to compute a
;;; unique, monotonic, cycle-checked total precedence order `pl = delta ++ spine`
;;; over arbitrary multi-parent diamond residency DAGs:
;;;   - `(reverse pl)` -> dependency-ordered Lazy Loading (`AnchorFloor` first,
;;;     shared diamond parents loaded once before any dependent child).
;;;   - `delta` prefix of `pl` (stopping strictly before `suffix: #t` `spine`) ->
;;;     precedence-ordered Dynamic Unloading & Exporting (children unloaded
;;;     strictly before shared parents; `AnchorFloor` NEVER unloaded).
;;;
;;; Backed directly by CBMC-verified C11 `csrc/core/lazy_expert_overclock.c`
;;; via minimal domain FFI `:tao3k/kontinuum/csrc/ffi-engine`.
;;; Uses built-in `:std/encoding/json` and `path-expand` (zero hand-built JSON).

(import (only-in :gerbil/runtime/c3 c4-linearize*)
        :std/encoding/json
        :tao3k/kontinuum/csrc/ffi-engine
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 headroom-overclock-desc
                 headroom-overclock-desc-usable-mib
                 headroom-overclock-desc-floor-mib
                 headroom-overclock-desc-cooldown-epochs
                 validate-headroom-overclock-desc!))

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
        c4-residency-node
        make-c4-residency-node
        c4-residency-node?
        c4-residency-node-id
        c4-residency-node-layer
        c4-residency-node-expert
        c4-residency-node-stratum
        c4-residency-node-leverage
        c4-residency-node-floor?
        c4-residency-node-parents
        c4-residency-node-digest
        c4-linearize-residency-dag
        c4-lazy-load-order
        c4-lazy-unload-order
        c4-lazy-loader
        c4-lazy-loader?
        c4-lazy-loader-create
        c4-lazy-loader-create-from-profile
        c4-lazy-loader-destroy!
        c4-lazy-loader-load-order
        c4-lazy-loader-unload-order
        c4-lazy-loader-advance-epoch!
        c4-lazy-loader-bootstrap-floor!
        c4-lazy-loader-load-node!
        c4-lazy-loader-pin-node!
        c4-lazy-loader-unpin-node!
        c4-lazy-loader-alloc-overclock!
        c4-lazy-loader-shed-overclock!
        c4-lazy-loader-begin-drain!
        c4-lazy-loader-complete-drain!
        c4-lazy-loader-node-state
        c4-lazy-loader-node-rank
        c4-lazy-loader-telemetry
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

(def +lazy-no-parked-epoch+ #xFFFFFFFFFFFFFFFF)

(def (lazy-word-state w)   (bitwise-and w #x7))
(def (lazy-word-pins w)    (bitwise-and (arithmetic-shift w -3) #x1FFF))
(def (lazy-word-c4-rank w) (bitwise-and (arithmetic-shift w -16) #xFF))
(def (lazy-word-epoch w)   (bitwise-and (arithmetic-shift w -24) #xFFFFFFFFFF))

;;; =========================================================================
;;; 1. Native Gerbil C4 Linearization over Multi-Parent Expert Residency DAGs
;;; =========================================================================

(defstruct c4-residency-node
  ((id       : :symbol)
   (layer    : :fixnum)
   (expert   : :fixnum)
   (stratum  : :fixnum)    ;; 0 = AnchorFloor, 1 = SharedParent, 2 = DomainHot, 3 = EphemeralLeaf
   (leverage : :fixnum)    ;; Higher leverage stays resident longer among siblings
   (floor?   : :boolean)   ;; `#t` => C4 `suffix: #t` immutable baseline floor spine
   (parents  : :list)      ;; List of parent node IDs (multi-parent diamonds supported!)
   (digest   : :string))   ;; Content-addressed weight payload digest for 0-ULP reload audit
  final: #t)

(def (%node-id->str id)
  (if (symbol? id) (symbol->string id) (object->string id)))

(def (%c4-mixin-precedes? (a : c4-residency-node) (b : c4-residency-node)) => :boolean
  (let ((sa (c4-residency-node-stratum a))
        (sb (c4-residency-node-stratum b))
        (la (c4-residency-node-leverage a))
        (lb (c4-residency-node-leverage b)))
    (cond
     ((not (fx= sa sb)) (fx> sa sb))   ;; Higher stratum (more ephemeral) unloads earlier
     ((not (fx= la lb)) (fx< la lb))   ;; Lower leverage unloads earlier
     (else (string>? (%node-id->str (c4-residency-node-id a))
                     (%node-id->str (c4-residency-node-id b)))))))

(def (%c4-stable-sort xs less?)
  (def (insert x sorted)
    (cond
     ((null? sorted) (list x))
     ((less? x (car sorted)) (cons x sorted))
     (else (cons (car sorted) (insert x (cdr sorted))))))
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (lp (cdr rest) (insert (car rest) acc)))))

;; Compute the exact C4 precedence list `pl = delta ++ spine` for `root-id`
;; using native Gerbil `:gerbil/runtime/c3` `c4-linearize*`.
;; Statically rejects cycles and conflicting unrelated `suffix: #t` floor bases.
(def (c4-linearize-residency-dag (nodes-tbl :~ hash-table?) root-id) => :list
  (let ((memo     (make-hash-table))
        (visiting (make-hash-table)))
    (def (lookup id)
      (let ((nd (hash-get nodes-tbl id)))
        (unless nd (error "Unknown node in C4 residency DAG" id))
        (:- nd c4-residency-node)))
    (def (resolve id)
      (cond
       ((hash-get memo id) => identity)
       ((hash-get visiting id)
        (error "Cycle detected in C4 residency DAG" id))
       (else
        (hash-put! visiting id #t)
        (let* ((nd      (lookup id))
               (pnodes  (map lookup (c4-residency-node-parents nd)))
               (mixins  (%c4-stable-sort
                          (filter (lambda (p) (not (c4-residency-node-floor? p))) pnodes)
                          %c4-mixin-precedes?))
               (spines  (filter c4-residency-node-floor? pnodes))
               (ordered (map c4-residency-node-id (append mixins spines))))
          (for-each resolve ordered)
          (let-values (((pl _ss)
                        (c4-linearize*
                          (list id)
                          (if (null? ordered) '() (list ordered))
                          get-precedence-list: (lambda (pid) (hash-get memo pid))
                          suffix: (lambda (pid) (c4-residency-node-floor? (lookup pid)))
                          eq: eq?
                          get-name: %node-id->str)))
            (hash-remove! visiting id)
            (hash-put! memo id pl)
            pl)))))
    (:- (resolve root-id) :list)))

;; Forward dependency-ordered load sequence: `(reverse pl)` loads `AnchorFloor` FIRST,
;; shared diamond parents NEXT (at most once), and leaf/overclock strata LAST.
(def (c4-lazy-load-order (nodes-tbl :~ hash-table?) root-id) => :list
  (reverse (c4-linearize-residency-dag nodes-tbl root-id)))

;; Dynamic unload / export sequence: `delta` prefix of `pl`, strictly excluding
;; every `suffix: #t` `AnchorFloor` node!
(def (c4-lazy-unload-order (nodes-tbl :~ hash-table?) root-id) => :list
  (let ((pl (c4-linearize-residency-dag nodes-tbl root-id)))
    (filter (lambda (id)
              (not (c4-residency-node-floor? (:- (hash-get nodes-tbl id) c4-residency-node))))
            pl)))

;;; =========================================================================
;;; 2. C11-Backed C4 Lazy Expert Loader, Dynamic Unloader & Exporter
;;; =========================================================================

(defstruct c4-lazy-loader
  (ctx                         ;; C11 `kont_lazy_overclock_t*` foreign pointer
   nodes-tbl                   ;; hash: node-id -> c4-residency-node
   slot->node                  ;; hash: (cons layer expert) -> node-id
   (root-id      : :symbol)
   (load-order   : :list)      ;; `(reverse pl)`
   (unload-order : :list)      ;; `delta` prefix of `pl` (zero floor nodes)
   rank-table                  ;; hash: node-id -> c4_rank (0 = floor, 1..255 = unload priority)
   (n-layers     : :fixnum)
   (n-experts    : :fixnum)
   (expert-bytes : :integer))
  final: #t)

(def (c4-lazy-loader-create (nodes-list : :list)
                            (root-id : :symbol)
                            (n-layers : :fixnum)
                            (n-experts : :fixnum)
                            (expert-bytes : :integer)
                            (usable-bytes : :integer)
                            (floor-bytes : :integer)
                            (cooldown-epochs : :fixnum))
  => c4-lazy-loader
  (let ((tbl      (make-hash-table))
        (slot-tbl (make-hash-table))
        (rank-tbl (make-hash-table)))
    (for-each
      (lambda (nd)
        (let ((n (:- nd c4-residency-node)))
          (hash-put! tbl (c4-residency-node-id n) n)
          (hash-put! slot-tbl
                     (cons (c4-residency-node-layer n) (c4-residency-node-expert n))
                     (c4-residency-node-id n))))
      nodes-list)
    (let* ((pl         (c4-linearize-residency-dag tbl root-id))
           (load-ord   (reverse pl))
           (unload-ord (filter (lambda (id)
                                 (not (c4-residency-node-floor? (:- (hash-get tbl id) c4-residency-node))))
                               pl))
           (ctx        (c-kont-lazy-overclock-create
                         n-layers n-experts expert-bytes usable-bytes floor-bytes cooldown-epochs)))
      (unless ctx
        (error "kont_lazy_overclock_create failed (invalid budget or geometry)"
               n-layers n-experts usable-bytes floor-bytes))
      ;; Stamp C4 ranks onto C11 atomic words:
      ;;   - `AnchorFloor` (`floor? = #t`): `c4_rank = 0` (NEVER evicted!)
      ;;   - Dynamic `delta` nodes: strictly descending ranks `n-dyn, n-dyn-1, ..., 1`
      ;;     so head of `pl` (most-ephemeral leaf child) ALWAYS has higher rank than
      ;;     any shared parent further toward `spine`!
      (let* ((n-dyn (length unload-ord)))
        (when (fx> n-dyn 255)
          (c-kont-lazy-overclock-destroy ctx)
          (error "C4 residency DAG exceeds 255 dynamic rank slots" n-dyn))
        (for-each
          (lambda (id)
            (let ((n (:- (hash-get tbl id) c4-residency-node)))
              (when (c4-residency-node-floor? n)
                (hash-put! rank-tbl id 0)
                (c-kont-lazy-set-c4-rank ctx (c4-residency-node-layer n)
                                             (c4-residency-node-expert n) 0))))
          pl)
        (let lp ((xs unload-ord) (r n-dyn))
          (unless (null? xs)
            (let* ((id (car xs))
                   (n  (:- (hash-get tbl id) c4-residency-node)))
              (hash-put! rank-tbl id r)
              (c-kont-lazy-set-c4-rank ctx (c4-residency-node-layer n)
                                           (c4-residency-node-expert n) r)
              (lp (cdr xs) (fx- r 1))))))
      (make-c4-lazy-loader ctx tbl slot-tbl root-id load-ord unload-ord
                           rank-tbl n-layers n-experts expert-bytes))))

;; Build a C4 lazy loader directly from a lowered `headroom-overclock-desc` profile.
(def (c4-lazy-loader-create-from-profile (desc : headroom-overclock-desc)
                                         (nodes-list : :list)
                                         (root-id : :symbol)
                                         (n-layers : :fixnum)
                                         (n-experts : :fixnum)
                                         (expert-bytes : :integer))
  => c4-lazy-loader
  (let* ((d (validate-headroom-overclock-desc! desc))
         (mib 1048576))
    (c4-lazy-loader-create
      nodes-list root-id n-layers n-experts expert-bytes
      (* (headroom-overclock-desc-usable-mib d) mib)
      (* (headroom-overclock-desc-floor-mib d) mib)
      (headroom-overclock-desc-cooldown-epochs d))))

(def (c4-lazy-loader-destroy! (ldr : c4-lazy-loader)) => :void
  (c-kont-lazy-overclock-destroy (c4-lazy-loader-ctx ldr))
  (void))

(def (c4-lazy-loader-advance-epoch! (ldr : c4-lazy-loader)) => :integer
  (:- (c-kont-lazy-advance-epoch (c4-lazy-loader-ctx ldr)) :integer))

(def (%lookup-node (ldr : c4-lazy-loader) (id : :symbol)) => c4-residency-node
  (let ((nd (hash-get (c4-lazy-loader-nodes-tbl ldr) id)))
    (unless nd (error "Unknown C4 residency node" id))
    (:- nd c4-residency-node)))

;; Bootstrap ONLY the `suffix: #t` `AnchorFloor` spine in `(reverse pl)` dependency order.
(def (c4-lazy-loader-bootstrap-floor! (ldr : c4-lazy-loader)) => :fixnum
  (let ((ctx    (c4-lazy-loader-ctx ldr))
        (loaded 0))
    (for-each
      (lambda (id)
        (let ((n (%lookup-node ldr id)))
          (when (c4-residency-node-floor? n)
            (when (fx= (c-kont-lazy-load-expert ctx (c4-residency-node-layer n)
                                                    (c4-residency-node-expert n)) 1)
              (set! loaded (fx+ loaded 1))))))
      (c4-lazy-loader-load-order ldr))
    loaded))

;; On-demand lazy load of `target-id` AND its entire transitive C4 ancestor closure
;; in strict `(reverse pl)` dependency order (shared diamond parents load once first!).
(def (c4-lazy-loader-load-node! (ldr : c4-lazy-loader) (target-id : :symbol)) => :list
  (let* ((ctx      (c4-lazy-loader-ctx ldr))
         (tbl      (c4-lazy-loader-nodes-tbl ldr))
         (dep-ord  (c4-lazy-load-order tbl target-id))
         (loaded   '()))
    (for-each
      (lambda (id)
        (let* ((n  (%lookup-node ldr id))
               (ok (c-kont-lazy-load-expert ctx (c4-residency-node-layer n)
                                                (c4-residency-node-expert n))))
          (when (fx= ok 1)
            (set! loaded (cons id loaded)))))
      dep-ord)
    (reverse loaded)))

(def (c4-lazy-loader-pin-node! (ldr : c4-lazy-loader) (id : :symbol)) => :boolean
  (let ((n (%lookup-node ldr id)))
    (fx= (c-kont-lazy-pin-expert (c4-lazy-loader-ctx ldr)
                                 (c4-residency-node-layer n)
                                 (c4-residency-node-expert n)) 1)))

(def (c4-lazy-loader-unpin-node! (ldr : c4-lazy-loader) (id : :symbol)) => :boolean
  (let ((n (%lookup-node ldr id)))
    (fx= (c-kont-lazy-unpin-expert (c4-lazy-loader-ctx ldr)
                                   (c4-residency-node-layer n)
                                   (c4-residency-node-expert n)) 1)))

(def (c4-lazy-loader-alloc-overclock! (ldr : c4-lazy-loader)
                                      (lane : :fixnum)
                                      (delta-bytes : :integer)) => :boolean
  (fx= (c-kont-lazy-alloc-overclock (c4-lazy-loader-ctx ldr) lane delta-bytes) 1))

(def (c4-lazy-loader-shed-overclock! (ldr : c4-lazy-loader)
                                     (target-bytes : :integer)) => :integer
  (:- (c-kont-lazy-shed-overclock (c4-lazy-loader-ctx ldr) target-bytes) :integer))

;; Begin C4-precedence-ordered dynamic drain of ONE unpinned, cooled, non-floor expert.
;; Returns the drained node-id symbol, or `#f` if none is eligible.
(def (c4-lazy-loader-begin-drain! (ldr : c4-lazy-loader)
                                  (emergency-crit? : :boolean := #f))
  (let ((packed (c-kont-lazy-begin-drain-c4-packed
                  (c4-lazy-loader-ctx ldr) (if emergency-crit? 1 0))))
    (if (< packed 0)
      #f
      (let* ((layer  (arithmetic-shift packed -32))
             (expert (bitwise-and packed #xFFFFFFFF)))
        (hash-get (c4-lazy-loader-slot->node ldr) (cons layer expert))))))

;; Complete drain of `id` strictly after tri-domain QSBR (`cpu > retire && gpu > retire && parked > retire`).
(def (c4-lazy-loader-complete-drain! (ldr : c4-lazy-loader)
                                     (id : :symbol)
                                     (cpu-safe-ep : :integer)
                                     (gpu-fence-ep : :integer)
                                     (min-parked-ep : :integer := +lazy-no-parked-epoch+)
                                     (export-to-warm? : :boolean := #f)) => :boolean
  (let ((n (%lookup-node ldr id)))
    (fx= (c-kont-lazy-complete-drain-qsbr
           (c4-lazy-loader-ctx ldr)
           (c4-residency-node-layer n)
           (c4-residency-node-expert n)
           cpu-safe-ep gpu-fence-ep min-parked-ep
           (if export-to-warm? 1 0)) 1)))

(def (c4-lazy-loader-node-state (ldr : c4-lazy-loader) (id : :symbol)) => :fixnum
  (let ((n (%lookup-node ldr id)))
    (:- (lazy-word-state
          (c-kont-lazy-slot-word (c4-lazy-loader-ctx ldr)
                                 (c4-residency-node-layer n)
                                 (c4-residency-node-expert n)))
        :fixnum)))

(def (c4-lazy-loader-node-rank (ldr : c4-lazy-loader) (id : :symbol)) => :fixnum
  (let ((n (%lookup-node ldr id)))
    (:- (lazy-word-c4-rank
          (c-kont-lazy-slot-word (c4-lazy-loader-ctx ldr)
                                 (c4-residency-node-layer n)
                                 (c4-residency-node-expert n)))
        :fixnum)))

(def (c4-lazy-loader-telemetry (ldr : c4-lazy-loader))
  (let ((ctx (c4-lazy-loader-ctx ldr)))
    (hash ("usable_bytes"          (c-kont-lazy-overclock-stat-field ctx 0))
          ("floor_bytes"           (c-kont-lazy-overclock-stat-field ctx 1))
          ("headroom_cap_bytes"    (c-kont-lazy-overclock-stat-field ctx 2))
          ("hot_expert_bytes"      (c-kont-lazy-overclock-stat-field ctx 3))
          ("overclock_total_bytes" (c-kont-lazy-overclock-stat-field ctx 4))
          ("oc_amx_pretrans_bytes" (c-kont-lazy-overclock-stat-field ctx 5))
          ("oc_spec_tree_bytes"    (c-kont-lazy-overclock-stat-field ctx 6))
          ("oc_cow_prefix_bytes"   (c-kont-lazy-overclock-stat-field ctx 7))
          ("oc_lookahead_bytes"    (c-kont-lazy-overclock-stat-field ctx 8))
          ("free_headroom_bytes"   (c-kont-lazy-overclock-stat-field ctx 9))
          ("hot_slots"             (c-kont-lazy-overclock-stat-field ctx 10))
          ("pinned_slots"          (c-kont-lazy-overclock-stat-field ctx 11))
          ("draining_slots"        (c-kont-lazy-overclock-stat-field ctx 12))
          ("exported_warm_slots"   (c-kont-lazy-overclock-stat-field ctx 13))
          ("epoch_clock"           (c-kont-lazy-overclock-stat-field ctx 14))
          ("lazy_loads"            (c-kont-lazy-overclock-stat-field ctx 15))
          ("warm_rehydrates"       (c-kont-lazy-overclock-stat-field ctx 16))
          ("dynamic_unloads"       (c-kont-lazy-overclock-stat-field ctx 17))
          ("exports_to_warm"       (c-kont-lazy-overclock-stat-field ctx 18))
          ("hysteresis_skips"      (c-kont-lazy-overclock-stat-field ctx 19))
          ("qsbr_deferred"         (c-kont-lazy-overclock-stat-field ctx 20))
          ("oc_shed_events"        (c-kont-lazy-overclock-stat-field ctx 21))
          ("oc_shed_bytes"         (c-kont-lazy-overclock-stat-field ctx 22)))))

;;; =========================================================================
;;; 3. C4 Precedence JSON Exporter & Rehydrator (`:std/encoding/json` + `path-expand`)
;;; =========================================================================

;; Export residency descriptors in canonical C4 unload-precedence order (`delta`)
;; followed by `AnchorFloor` (`spine`) metadata using built-in `:std/encoding/json`.
(def (c4-lazy-exporter-export-manifest! (ldr : c4-lazy-loader)
                                        (dir : :string)
                                        (filename : :string := "c4-residency-manifest.json"))
  => :string
  (let* ((manifest-path (path-expand filename dir))
         (entries
          (map (lambda (id)
                 (let* ((n  (%lookup-node ldr id))
                        (w  (c-kont-lazy-slot-word (c4-lazy-loader-ctx ldr)
                                                   (c4-residency-node-layer n)
                                                   (c4-residency-node-expert n))))
                   (hash ("id"       (%node-id->str id))
                         ("layer"    (c4-residency-node-layer n))
                         ("expert"   (c4-residency-node-expert n))
                         ("floor"    (c4-residency-node-floor? n))
                         ("c4_rank"  (lazy-word-c4-rank w))
                         ("state"    (lazy-word-state w))
                         ("epoch"    (lazy-word-epoch w))
                         ("digest"   (c4-residency-node-digest n)))))
               (append (c4-lazy-loader-unload-order ldr)
                       (filter (lambda (id)
                                 (c4-residency-node-floor? (%lookup-node ldr id)))
                               (c4-lazy-loader-load-order ldr)))))
         (payload
          (hash ("schema"       "kontinuum.c4-lazy-residency.v1")
                ("root"         (%node-id->str (c4-lazy-loader-root-id ldr)))
                ("load_order"   (map %node-id->str (c4-lazy-loader-load-order ldr)))
                ("unload_order" (map %node-id->str (c4-lazy-loader-unload-order ldr)))
                ("telemetry"    (c4-lazy-loader-telemetry ldr))
                ("entries"      entries))))
    (call-with-output-file (list path: manifest-path create: 'maybe truncate: #t)
      (lambda (p)
        (display (json->string payload) p)
        (newline p)))
    (:- manifest-path :string)))

;; Rehydrate exported or cold nodes from a persisted C4 manifest strictly in
;; `(reverse pl)` dependency order, verifying content-addressed digests (0-ULP audit).
(def %c4-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (c4-lazy-exporter-rehydrate-manifest! (ldr : c4-lazy-loader)
                                           (manifest-path : :string))
  => :list
  (let* ((raw-str (call-with-input-file manifest-path
                    (lambda (p) (read-line p #f))))
         (doc     (string->json raw-str %c4-json-read-opts))
         (entries (hash-get doc "entries"))
         (digests (make-hash-table))
         (rehydrated '()))
    (for-each
      (lambda (e)
        (hash-put! digests (string->symbol (hash-get e "id")) (hash-get e "digest")))
      entries)
    (for-each
      (lambda (id)
        (let* ((n   (%lookup-node ldr id))
               (exp (hash-get digests id)))
          (when exp
            (unless (string=? exp (c4-residency-node-digest n))
              (error "0-ULP digest mismatch during C4 manifest rehydration"
                     id exp (c4-residency-node-digest n)))
            (when (fx= (c-kont-lazy-load-expert (c4-lazy-loader-ctx ldr)
                                                (c4-residency-node-layer n)
                                                (c4-residency-node-expert n)) 1)
              (set! rehydrated (cons id rehydrated))))))
      (c4-lazy-loader-load-order ldr))
    (reverse rehydrated)))
