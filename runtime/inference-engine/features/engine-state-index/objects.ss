;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/objects
;;; Feature:   LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`)
;;;
;;; Wait-free COW-first with POO-slot-fallback engine state resolution backed by
;;; an immutable COW atomic-box index (ZERO global `*engine-state-index-mu*` mutex!).
;;;
;;; Matches `LockFreeEngineIndexAndTopicDirectorySafety.lean` (Theorem 5) and
;;; `lockfree_engine_index_and_topic_directory_spec.qnt` 1:1.
;;; Synchronized with:
;;;   - `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .o .slot? .ref object? force-object)
        "types.ss")

(export
  create-engine-state-index
  engine-state-index-register!
  engine-state-index-unregister!
  engine-state-index-lookup
  engine-state-index-stats
  EngineStateIndexExports
  EnableEngineStateIndex
  EngineStateIndexContract.
  engine-state-index-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def (create-engine-state-index) => engine-state-index
  (make-engine-state-index
    (make-atomic-box '())
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%alist-remove-eq xs key)
  (let lp ((rest xs) (acc '()) (found? #f))
    (if (null? rest)
      (if found? (reverse acc) xs)
      (let ((pr (car rest)))
        (if (eq? (car pr) key)
          (lp (cdr rest) acc #t)
          (lp (cdr rest) (cons pr acc) found?))))))

;; Lock-free CAS registration `handle -> state` (replaces any prior binding for `handle`).
;; Eagerly materializes POO objects before cross-thread publication so concurrent `.ref`
;; calls cannot race on lazy POO slot-table initialization.
(def (engine-state-index-register! (idx : engine-state-index) handle state) => :void
  (when (object? handle)
    (force-object handle))
  (let ((eb (engine-state-index-entries-box idx)))
    (let lp ()
      (let* ((cur  (atomic-box-ref eb (memory-order acquire)))
             (base (if (assq handle cur) (%alist-remove-eq cur handle) cur))
             (next (cons (cons handle state) base)))
        (if (eq? (atomic-box-compare-and-swap! eb cur next (memory-order acquire-release)) cur)
          (begin
            (atomic-fxbox-fetch-add! (engine-state-index-gen-box idx) 1 (memory-order release))
            (atomic-fxbox-fetch-add! (engine-state-index-reg-cnt-box idx) 1 (memory-order relaxed))
            (void))
          (lp))))))

;; Lock-free CAS removal of `handle`.
(def (engine-state-index-unregister! (idx : engine-state-index) handle) => :boolean
  (let ((eb (engine-state-index-entries-box idx)))
    (let lp ()
      (let* ((cur (atomic-box-ref eb (memory-order acquire)))
             (hit (assq handle cur)))
        (if (not hit)
          #f
          (let ((next (%alist-remove-eq cur handle)))
            (if (eq? (atomic-box-compare-and-swap! eb cur next (memory-order acquire-release)) cur)
              (begin
                (atomic-fxbox-fetch-add! (engine-state-index-gen-box idx) 1 (memory-order release))
                #t)
              (lp))))))))

;; 100% wait-free lookup:
;;   1. Zero-allocation acquire read on immutable COW index for registered handles.
;;   2. POO-slot fallback for unregistered or post-unregister POO objects.
;; `pred?` validates the resolved state type (e.g. `engine-runtime-state?`).
(def (engine-state-index-lookup (idx : engine-state-index) x (pred? : :procedure))
  (let* ((cur (atomic-box-ref (engine-state-index-entries-box idx) (memory-order acquire)))
         (hit (and (pair? cur) (assq x cur))))
    (if (and hit (pred? (cdr hit)))
      (begin
        (atomic-fxbox-fetch-add!
          (if (object? x)
            (engine-state-index-poo-hits-box idx)
            (engine-state-index-cow-hits-box idx))
          1 (memory-order relaxed))
        (cdr hit))
      (let ((fast (and (object? x)
                       (.slot? x 'engine-state)
                       (let ((st (.ref x 'engine-state)))
                         (and (pred? st) st)))))
        (if fast
          (begin
            (atomic-fxbox-fetch-add! (engine-state-index-poo-hits-box idx) 1 (memory-order relaxed))
            fast)
          #f)))))

(def (engine-state-index-stats (idx : engine-state-index)) => :list
  (list (cons 'generation      (atomic-fxbox-ref (engine-state-index-gen-box idx) (memory-order acquire)))
        (cons 'poo-fast-hits   (atomic-fxbox-ref (engine-state-index-poo-hits-box idx) (memory-order acquire)))
        (cons 'cow-fallback-hits (atomic-fxbox-ref (engine-state-index-cow-hits-box idx) (memory-order acquire)))
        (cons 'registrations   (atomic-fxbox-ref (engine-state-index-reg-cnt-box idx) (memory-order acquire)))
        (cons 'fallback-count  (length (atomic-box-ref (engine-state-index-entries-box idx) (memory-order acquire))))))

(def EngineStateIndexExports
  (.o (feature := 'engine-state-index)
      (implementation := 'poo-slot-fastpath-and-lockfree-cow-index)
      (library := 'tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/interface)
      (base-policy := EngineStateIndexBase.)
      (policy := LockFreeEngineStateIndexPolicy.)
      (create-index := create-engine-state-index)
      (register! := engine-state-index-register!)
      (unregister! := engine-state-index-unregister!)
      (lookup := engine-state-index-lookup)
      (stats := engine-state-index-stats)))

(force-object EngineStateIndexExports)

(def (EnableEngineStateIndex (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (engine-state-index := EngineStateIndexExports))))
    (force-object obj)
    obj))

(.def (EngineStateIndexContract. self)
  contract-version:   'runtime-inference-engine-state-index-contract
  zero-mutex?:        #t
  wait-free-lookup?:  #t
  eager-poo-seal?:    #t)

(force-object EngineStateIndexContract.)

(def (engine-state-index-sealed?) => :boolean
  (and (eq? (.@ EngineStateIndexContract. contract-version)
            'runtime-inference-engine-state-index-contract)
       (eq? (.@ EngineStateIndexContract. zero-mutex?) #t)
       (eq? (.@ EngineStateIndexContract. wait-free-lookup?) #t)
       (eq? (.@ EngineStateIndexContract. eager-poo-seal?) #t)
       (object? EngineStateIndexExports)))
