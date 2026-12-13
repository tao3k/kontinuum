;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dynamic Mix / Remove-Mix Expert Residency Algebra
;;; (`runtime/residency/expert-mixin.ss`, `REQ-DELC-27`).
;;;
;;; Every floor anchor and dynamic MoE expert is a first-class prototype mixin
;;; using `=>` slot refinement (`stratum-append-floor` / `stratum-prepend-dynamic`):
;;;   - `.mix` dynamically composes expert prototypes onto the live model
;;;     prototype; Gerbil's native C4 linearization automatically computes the
;;;     exact precedence list (leaves first, shared diamond parents after leaves,
;;;     floor anchors pinned forever at the tail).
;;;   - `remove-mix` removes a weak leaf expert mixin (or pops the C4-head
;;;     weakest unpinned leaf) and recomposes via `.mix`, strictly protecting
;;;     floor strata (`rank == 0`) and GPU-pinned (`pins > 0`) experts while
;;;     synchronizing the C4 precedence ranks straight into `lazy-overclock-ctx`.
;;; Strictly ZERO direct C/FFI imports, ZERO unguarded mutex locks, `RUNTIME_IMPORTS_SERVER=0`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .o .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 ResidencyStratum.
                 stratum-append-floor
                 stratum-prepend-dynamic))

(export make-floor-expert-mixin
        make-dynamic-expert-mixin
        compose-expert-mixins
        build-model-expert-stratum
        (struct-out expert-mixin-chain)
        expert-mixin-chain-from-proto
        expert-mixin-chain-proto
        expert-mixin-chain-unload-ids
        expert-mixin-chain-load-ids
        expert-mixin-chain-mix!
        expert-mixin-chain-remove-mix!
        expert-mixin-chain-pop-weakest-unpinned!
        expert-mixin-chain-attach!
        expert-mixin-chain-lookup)

;; Floor mixin (`=>` appends onto `floor-strata`, rank 0).
(def (make-floor-expert-mixin (id : :symbol) (layer : :fixnum)
                              (expert : :fixnum) (digest : :string := "floor"))
  (.o floor-strata: => (lambda (xs) (stratum-append-floor xs id layer expert digest))))

;; Dynamic expert mixin (`=>` prepends onto `dynamic-strata`).
(def (make-dynamic-expert-mixin (id : :symbol) (layer : :fixnum)
                                (expert : :fixnum) (digest : :string := "dynamic"))
  (.o dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs id layer expert digest))))

;; Compose `[m_1 m_2 ... m_k]` onto `base-proto` via `.mix` so `m_1` sits at the
;; C4 head (highest override precedence & first weak-evict) and `base-proto` sits
;; at the C4 tail (`ResidencyStratum.` + floor anchors).
(def (compose-expert-mixins base-proto (mixins : :list))
  (let lp ((rs (reverse mixins)) (acc base-proto))
    (if (null? rs)
      acc
      (lp (cdr rs) (.mix (car rs) acc)))))

;; Build a model-blind prototype chain for any MoE model using genuine `.mix` + `=>`.
(def (build-model-expert-stratum (n-layers : :fixnum)
                                 (n-experts : :fixnum)
                                 (top-k : :fixnum := 2))
  (let* ((nl     (fxmax 1 n-layers))
         (ne     (fxmax 1 n-experts))
         (k      (fxmax 1 (fxmin ne top-k)))
         (mk-id  (lambda (l e)
                   (string->symbol (string-append "exp-l" (number->string l) "-e" (number->string e)))))
         (base   ResidencyStratum.)
         (mid-ms '())
         (leaf-ms '())
         (dyn-n  0))
    (let lp ((e 0))
      (when (fx< e k)
        (set! base (.mix (make-floor-expert-mixin (mk-id 0 e) 0 e "floor-anchor") base))
        (lp (fx+ e 1))))
    (let llp ((l 0))
      (when (and (fx< l nl) (fx< dyn-n 254))
        (let elp ((e 0))
          (when (and (fx< e ne) (fx< dyn-n 254))
            (unless (and (fx= l 0) (fx< e k))
              (let* ((id (mk-id l e))
                     (m  (make-dynamic-expert-mixin id l e (if (fx< e (fxmin ne (fx* k 2))) "mid" "leaf"))))
                (if (fx< e (fxmin ne (fx* k 2)))
                  (set! mid-ms (cons m mid-ms))
                  (set! leaf-ms (cons m leaf-ms)))
                (set! dyn-n (fx+ dyn-n 1))))
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (compose-expert-mixins
      (compose-expert-mixins base (reverse mid-ms))
      (reverse leaf-ms))))

;; Thread-safe dynamic mixin chain synchronized with `lazy-overclock-ctx`.
;; `entries` is an ordered list of `(list id layer expert mixin-proto)` in C4 head-first order.
(defstruct expert-mixin-chain
  (mu
   base-proto          ;; Immutable base (`ResidencyStratum.` + floor anchors)
   entries             ;; list of `(list id layer expert mixin-proto)` in C4 head-first order
   composed-proto      ;; Cached prototype `(.mix ... base-proto)`
   floor-ids)          ;; eq? hash of floor anchor IDs (NEVER removable!)
  final: #t)

(def (%recompute-composed! (ch : expert-mixin-chain))
  (let ((p (compose-expert-mixins
             (expert-mixin-chain-base-proto ch)
             (map cadddr (expert-mixin-chain-entries ch)))))
    (set! (expert-mixin-chain-composed-proto ch) p)
    p))

;; Sync C4 linearization ranks directly from `(.call composed-proto .unload-plan)` into `ctx`.
(def (%sync-c4-ranks-to-ctx! proto ctx) => :void
  (when (and (lazy-overclock-ctx? ctx) (not (lazy-overclock-closed? ctx)))
    (let ((load-specs   (:- (.call proto .load-plan) :list))
          (unload-specs (:- (.call proto .unload-plan) :list)))
      (for-each
        (lambda (sp)
          (when (list-ref sp 3)
            (lazy-set-c4-rank! ctx (list-ref sp 1) (list-ref sp 2) 0)))
        load-specs)
      (let lp ((xs unload-specs) (r (length unload-specs)))
        (unless (null? xs)
          (let ((sp (car xs)))
            (lazy-set-c4-rank! ctx (list-ref sp 1) (list-ref sp 2) (min 255 r))
            (lp (cdr xs) (fx- r 1)))))))
  (void))

;; Construct a dynamic `expert-mixin-chain` from any existing `ResidencyStratum.` prototype.
(def (expert-mixin-chain-from-proto initial-proto) => expert-mixin-chain
  (let* ((load-specs   (:- (.call initial-proto .load-plan) :list))
         (unload-specs (:- (.call initial-proto .unload-plan) :list))
         (fl-tbl       (make-hash-table-eq))
         (base         ResidencyStratum.)
         (ents         '()))
    (for-each
      (lambda (sp)
        (when (list-ref sp 3)
          (let ((id (list-ref sp 0)))
            (hash-put! fl-tbl id #t)
            (set! base (.mix (make-floor-expert-mixin id (list-ref sp 1) (list-ref sp 2) (list-ref sp 4))
                             base)))))
      load-specs)
    (set! ents
      (map (lambda (sp)
             (let ((id (list-ref sp 0))
                   (l  (list-ref sp 1))
                   (e  (list-ref sp 2))
                   (dg (list-ref sp 4)))
               (list id l e (make-dynamic-expert-mixin id l e dg))))
           unload-specs))
    (let ((ch (make-expert-mixin-chain (make-completion-fifo-gate 'expert-mixin-chain) base ents initial-proto fl-tbl)))
      (%recompute-composed! ch)
      ch)))

(def (expert-mixin-chain-proto (ch : expert-mixin-chain))
  (with-completion-fifo-gate (expert-mixin-chain-mu ch)
    (expert-mixin-chain-composed-proto ch)))

(def (expert-mixin-chain-unload-ids (ch : expert-mixin-chain)) => :list
  (:- (.call (expert-mixin-chain-proto ch) .unload-ids) :list))

(def (expert-mixin-chain-load-ids (ch : expert-mixin-chain)) => :list
  (:- (.call (expert-mixin-chain-proto ch) .load-ids) :list))

;; Dynamically `.mix` an expert mixin onto the C4 head (deduplicating any prior entry
;; for `id` so re-mixing promotes it cleanly to C4 head, NEVER altering floor anchors).
;; RT-86: Validates non-negative `(layer, expert)` and `ctx` bounds fail-closed.
(def (expert-mixin-chain-mix! (ch : expert-mixin-chain)
                              (id : :symbol)
                              (layer : :fixnum)
                              (expert : :fixnum)
                              (digest : :string := "dynamic")
                              (ctx #f))
  (cond
    ((and (lazy-overclock-ctx? ctx) (lazy-overclock-closed? ctx))
     (values 'closed (expert-mixin-chain-proto ch)))
    ((or (fx< layer 0) (fx< expert 0)
         (and (lazy-overclock-ctx? ctx)
              (or (fx>= layer (lazy-overclock-ctx-n-layers ctx))
                  (fx>= expert (lazy-overclock-ctx-n-experts ctx)))))
     (values 'out-of-bounds (expert-mixin-chain-proto ch)))
    (else
     (with-completion-fifo-gate (expert-mixin-chain-mu ch)
       (cond
         ((hash-key? (expert-mixin-chain-floor-ids ch) id)
          (values 'floor-protected (expert-mixin-chain-composed-proto ch)))
         ((and (not (let lp ((xs (expert-mixin-chain-entries ch)))
                      (and (pair? xs) (or (eq? (caar xs) id) (lp (cdr xs))))))
               (fx>= (length (expert-mixin-chain-entries ch)) 255))
          (values 'rank-cap-reached (expert-mixin-chain-composed-proto ch)))
         (else
          (let* ((kept  (filter (lambda (e) (not (eq? (car e) id)))
                                (expert-mixin-chain-entries ch)))
                 (mixin (make-dynamic-expert-mixin id layer expert digest)))
            (set! (expert-mixin-chain-entries ch)
              (cons (list id layer expert mixin) kept))
            (let ((p (%recompute-composed! ch)))
              (%sync-c4-ranks-to-ctx! p ctx)
              (values 'mixed p)))))))))

;; Internal single-lock remove helper (caller holds `expert-mixin-chain-mu`).
(def (%remove-mix-locked! (ch : expert-mixin-chain) (id : :symbol) ctx)
  (cond
    ((hash-key? (expert-mixin-chain-floor-ids ch) id)
     (values 'floor-protected #f (expert-mixin-chain-composed-proto ch)))
    (else
     (let ((found (let lp ((xs (expert-mixin-chain-entries ch)))
                    (cond ((null? xs) #f)
                          ((eq? (caar xs) id) (car xs))
                          (else (lp (cdr xs)))))))
       (if (not found)
         (values 'not-found #f (expert-mixin-chain-composed-proto ch))
         (let* ((l (cadr found))
                (e (caddr found))
                (pinned? (and (lazy-overclock-ctx? ctx)
                              (let ((w (lazy-slot-word ctx l e)))
                                (or (fx= (lazy-unpack-state w) 3)
                                    (fx> (lazy-unpack-pins w) 0))))))
           (if pinned?
             (values 'pinned-active #f (expert-mixin-chain-composed-proto ch))
             (begin
               (set! (expert-mixin-chain-entries ch)
                 (filter (lambda (x) (not (eq? (car x) id)))
                         (expert-mixin-chain-entries ch)))
               (let ((p (%recompute-composed! ch)))
                 (when (lazy-overclock-ctx? ctx)
                   (lazy-set-c4-rank! ctx l e 255))
                 (%sync-c4-ranks-to-ctx! p ctx)
                 (values 'removed (list id l e) p))))))))))

;; Dynamically `remove-mix` an expert mixin from the live prototype chain,
;; strictly protecting floor anchors (`'floor-protected`) and GPU-pinned experts
;; (`'pinned-active`) before recomposing via `.mix`.
(def (expert-mixin-chain-remove-mix! (ch : expert-mixin-chain)
                                     (id : :symbol)
                                     (ctx #f))
  (if (and (lazy-overclock-ctx? ctx) (lazy-overclock-closed? ctx))
    (values 'closed #f (expert-mixin-chain-proto ch))
    (with-completion-fifo-gate (expert-mixin-chain-mu ch)
      (%remove-mix-locked! ch id ctx))))

;; Pop & `remove-mix` the C4-head weakest unpinned dynamic leaf expert from the chain
;; atomically under ONE lock acquisition (RT-86: eliminates scan-to-remove TOCTOU!),
;; strictly skipping any GPU-pinned experts and NEVER touching floor anchors.
(def (expert-mixin-chain-pop-weakest-unpinned! (ch : expert-mixin-chain) (ctx #f))
  (if (and (lazy-overclock-ctx? ctx) (lazy-overclock-closed? ctx))
    (values 'closed #f (expert-mixin-chain-proto ch))
    (with-completion-fifo-gate (expert-mixin-chain-mu ch)
      (let ((cand (let lp ((xs (expert-mixin-chain-entries ch)))
                    (if (null? xs)
                      #f
                      (let* ((ent (car xs))
                             (id  (car ent))
                             (l   (cadr ent))
                             (e   (caddr ent))
                             (pinned? (and (lazy-overclock-ctx? ctx)
                                           (let ((w (lazy-slot-word ctx l e)))
                                             (or (fx= (lazy-unpack-state w) 3)
                                                 (fx> (lazy-unpack-pins w) 0))))))
                        (if pinned? (lp (cdr xs)) id))))))
        (if cand
          (%remove-mix-locked! ch cand ctx)
          (values 'none-eligible #f (expert-mixin-chain-composed-proto ch)))))))

;; Weak-keyed handle -> `expert-mixin-chain` registry keeping `c4-lazy-handle` ABI intact.
(def *expert-chain-reg-mu*  (make-completion-fifo-gate 'expert-mixin-chain-registry))
(def *expert-chain-reg-tbl* (make-table weak-keys: #t test: eq?))

(def (expert-mixin-chain-attach! handle proto)
  (let ((ch (expert-mixin-chain-from-proto proto)))
    (with-completion-fifo-gate *expert-chain-reg-mu*
      (table-set! *expert-chain-reg-tbl* handle ch))
    handle))

(def (expert-mixin-chain-lookup handle)
  (with-completion-fifo-gate *expert-chain-reg-mu*
    (table-ref *expert-chain-reg-tbl* handle #f)))
