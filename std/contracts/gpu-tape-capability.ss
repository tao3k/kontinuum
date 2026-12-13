;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Blind GPU Crucible Capability Registry & Scoped RAII Buffer Tracker
;;; (`std/contracts/gpu-tape-capability.ss`).
;;;
;;; Breaks every reverse `kernel/tile-crucible -> runtime` dependency edge by
;;; inverting control through a pure Tier-1 capability contract:
;;;   - `runtime/inference-engine/device-evaluator.ss` registers the live Metal
;;;     capability backend at module load (downward `runtime -> std`).
;;;   - `kernel/tile-crucible/*` invokes ONLY these blind capability hooks
;;;     (downward `kernel -> std`), failing closed when unregistered.
;;;   - `with-gpu-cap-buf-scope` guarantees zero device buffer leaks on both
;;;     normal completion and exception unwind (Lean 4 Theorems 53 & 54).
;;;
;;; Strictly ZERO `kernel/` or `runtime/` imports, ZERO C/FFI, ZERO raw mutexes.

(import :std/sync/spinlock)

(export
  (struct-out gpu-crucible-capability)
  (struct-out gpu-cap-buf-scope)
  register-gpu-crucible-capability!
  unregister-gpu-crucible-capability!
  current-gpu-crucible-capability
  active-gpu-crucible-capability
  with-gpu-crucible-capability
  current-gpu-cap-buf-scope
  make-gpu-cap-buf-scope
  gpu-cap-scope-track!
  gpu-cap-scope-live-count
  gpu-cap-scope-free-all!
  with-gpu-cap-buf-scope
  gpu-cap-is-healthy
  gpu-cap-healthy?
  gpu-cap-compile-pso!
  gpu-cap-buf-alloc!
  gpu-cap-buf-free!
  gpu-cap-buf-xfer!
  gpu-cap-cb-dispatch-batch!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct gpu-crucible-capability
  ((id                : :symbol)
   (is-healthy-fn     : :t)
   (compile-pso-fn    : :t)
   (buf-alloc-fn      : :t)
   (buf-free-fn       : :t)
   (buf-xfer-fn       : :t)
   (dispatch-batch-fn : :t))
  transparent: #t
  final: #t)

;; Scoped LIFO buffer tracker protecting against device-memory leaks on normal
;; return or exception unwind (Lean 4 Theorem 54).
(defstruct gpu-cap-buf-scope
  ((lock    : :t)
   (buf-ids : :t))
  transparent: #t
  final: #t)

(def *gpu-cap-registry-lock* (SpinLock))
(def *registered-gpu-cap* #f)

(def current-gpu-crucible-capability (make-parameter #f))
(def current-gpu-cap-buf-scope       (make-parameter #f))

(def (register-gpu-crucible-capability! (cap : gpu-crucible-capability))
  (with-spin-lock *gpu-cap-registry-lock*
    (lambda () (set! *registered-gpu-cap* cap)))
  cap)

(def (unregister-gpu-crucible-capability!)
  (with-spin-lock *gpu-cap-registry-lock*
    (lambda () (set! *registered-gpu-cap* #f)))
  (void))

(def (active-gpu-crucible-capability)
  (or (current-gpu-crucible-capability)
      (with-spin-lock *gpu-cap-registry-lock*
        (lambda () *registered-gpu-cap*))))

(def (with-gpu-crucible-capability (cap : gpu-crucible-capability) thunk)
  (parameterize ((current-gpu-crucible-capability cap))
    (thunk)))

(def (new-gpu-cap-buf-scope) => gpu-cap-buf-scope
  (make-gpu-cap-buf-scope (SpinLock) '()))

(def (gpu-cap-scope-track! (scope : gpu-cap-buf-scope) (buf-id : :fixnum)) => :fixnum
  (when (fx>= buf-id 0)
    (with-spin-lock (gpu-cap-buf-scope-lock scope)
      (lambda ()
        (set! (gpu-cap-buf-scope-buf-ids scope)
              (cons buf-id (gpu-cap-buf-scope-buf-ids scope))))))
  buf-id)

(def (gpu-cap-scope-live-count (scope : gpu-cap-buf-scope)) => :fixnum
  (with-spin-lock (gpu-cap-buf-scope-lock scope)
    (lambda () (length (gpu-cap-buf-scope-buf-ids scope)))))

(def (gpu-cap-buf-free! (buf-id : :fixnum)) => :fixnum
  (let ((cap (active-gpu-crucible-capability)))
    (if (and cap (fx>= buf-id 0) (procedure? (gpu-crucible-capability-buf-free-fn cap)))
      ((gpu-crucible-capability-buf-free-fn cap) buf-id)
      -1)))

(def (gpu-cap-scope-free-all! (scope : gpu-cap-buf-scope)) => :fixnum
  (let ((ids (with-spin-lock (gpu-cap-buf-scope-lock scope)
               (lambda ()
                 (let ((cur (gpu-cap-buf-scope-buf-ids scope)))
                   (set! (gpu-cap-buf-scope-buf-ids scope) '())
                   cur)))))
    (let lp ((xs ids) (freed 0))
      (if (null? xs)
        freed
        (let ((rc (gpu-cap-buf-free! (car xs))))
          (lp (cdr xs) (if (fx= rc 0) (fx+ freed 1) freed)))))))

(def (with-gpu-cap-buf-scope thunk)
  (let ((scope (new-gpu-cap-buf-scope)))
    (unwind-protect
      (parameterize ((current-gpu-cap-buf-scope scope))
        (thunk))
      (gpu-cap-scope-free-all! scope))))

;; ── Fail-Closed Blind Capability Primitives (Lean 4 Theorem 53) ─────────────

(def (gpu-cap-is-healthy) => :fixnum
  (let ((cap (active-gpu-crucible-capability)))
    (if (and cap (procedure? (gpu-crucible-capability-is-healthy-fn cap)))
      (let ((r ((gpu-crucible-capability-is-healthy-fn cap))))
        (if (and (fixnum? r) (fx= r 1)) 1 0))
      0)))

(def (gpu-cap-healthy?) => :boolean
  (fx= (gpu-cap-is-healthy) 1))

(def (gpu-cap-compile-pso! (msl-src : :string) (fn-name : :string)) => :fixnum
  (let ((cap (active-gpu-crucible-capability)))
    (if (and cap (procedure? (gpu-crucible-capability-compile-pso-fn cap)))
      ((gpu-crucible-capability-compile-pso-fn cap) msl-src fn-name)
      -2)))

(def (gpu-cap-buf-alloc! (byte-len : :integer)) => :fixnum
  (let ((cap (active-gpu-crucible-capability)))
    (if (and cap (> byte-len 0) (procedure? (gpu-crucible-capability-buf-alloc-fn cap)))
      (let ((bid ((gpu-crucible-capability-buf-alloc-fn cap) byte-len)))
        (when (and (fixnum? bid) (fx>= bid 0))
          (let ((sc (current-gpu-cap-buf-scope)))
            (when (gpu-cap-buf-scope? sc)
              (gpu-cap-scope-track! sc bid))))
        bid)
      -1)))

(def (gpu-cap-buf-xfer! (buf-id : :fixnum) (byte-off : :integer) vec (byte-len : :integer) (is-write : :fixnum)) => :fixnum
  (let ((cap (active-gpu-crucible-capability)))
    (if (and cap (procedure? (gpu-crucible-capability-buf-xfer-fn cap)))
      ((gpu-crucible-capability-buf-xfer-fn cap) buf-id byte-off vec byte-len is-write)
      -1)))

(def (gpu-cap-cb-dispatch-batch! (ops-u32 : :u32vector) (n-ops : :fixnum) (iters : :fixnum)) => :integer
  (let ((cap (active-gpu-crucible-capability)))
    (if (and cap (procedure? (gpu-crucible-capability-dispatch-batch-fn cap)))
      ((gpu-crucible-capability-dispatch-batch-fn cap) ops-u32 n-ops iters)
      0)))
