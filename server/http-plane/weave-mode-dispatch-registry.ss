;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/weave-mode-dispatch-registry
;;; Plane:     Server.HttpPlane — Lock-Free `O(1)` Declarative `WEAVE` Ingress
;;;            Mode Dispatch Registry (`< 140 LOC`, `0` C/FFI, `0` raw OS mutexes).
;;;            Eliminates `O(K)` linear `else`-waterfall coupling across
;;;            `weave-*-ingress.ss` capabilities via atomic COW hash snapshots.

(import (only-in :clan/poo/object .def force-object)
        :std/sync/atomic
        :tao3k/kontinuum/std/telemetry/objects)

(export
  WeaveModeDispatchRegistryProto.
  http-weave-dispatch-registry-metrics
  reset-http-weave-dispatch-registry-metrics!
  register-http-weave-ingress-mode!
  http-weave-registered-modes
  http-weave-mode-registered?
  lookup-http-weave-registered-payload
  probe-http-weave-registered-zero-gpu-ready?
  dispatch-http-weave-registered-ingress!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (WeaveModeDispatchRegistryProto. self [])
  feature-name:        'http-weave-o1-mode-dispatch-registry
  implementation-name: 'atomic-cow-hash-weave-ingress-registry
  lookup-complexity:   'O-1-hash
  zero-mutex-cow?:     #t)

(force-object WeaveModeDispatchRegistryProto.)

(defstruct %weave-mode-entry
  ((payload-key : :string)
   (mode-sym    : :symbol)
   (zero-gpu-fn : :procedure)
   (handler-fn  : :procedure))
  transparent: #t final: #t)

(def +hwdr-tel-slots+
  '((registrations . 0) (o1-payload-hits . 1) (o1-zero-gpu-probes . 2)
    (o1-dispatches . 3) (unsupported-fallbacks . 4)))

(def %hwdr-sink
  (make-still-telemetry-sink
    5 '(hwdr-reg hwdr-hit hwdr-zgpu hwdr-disp hwdr-unsup)))

(def (%hwdr-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 5) (fx> delta 0))
    (telemetry-sink-record-slot! %hwdr-sink slot delta))
  (void))

(def (%hwdr-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %hwdr-sink slot))) s))

(def (reset-http-weave-dispatch-registry-metrics!) => :void
  (telemetry-sink-reset! %hwdr-sink) (void))

(def (http-weave-dispatch-registry-metrics) => :list
  (map (lambda (p) (cons (car p) (%hwdr-tel-ref (cdr p)))) +hwdr-tel-slots+))

;; Atomic COW pair: `(cons key-string-hash mode-symbol-hash)`
(def %registry-snapshot-box
  (make-atomic-box (cons (make-hash-table) (make-hash-table-eq))))

(def (register-http-weave-ingress-mode!
       (payload-key : :string) (mode-sym : :symbol)
       (zero-gpu-fn : :procedure) (handler-fn : :procedure)) => :symbol
  (let ((entry (make-%weave-mode-entry payload-key mode-sym zero-gpu-fn handler-fn)))
    (let retry ()
      (let* ((old   (atomic-box-ref %registry-snapshot-box (memory-order acquire)))
             (ktbl  (hash-copy (car old)))
             (mtbl  (hash-copy (cdr old))))
        (hash-put! ktbl payload-key entry)
        (hash-put! mtbl mode-sym entry)
        (if (eq? (atomic-box-compare-and-swap! %registry-snapshot-box old (cons ktbl mtbl)
                                               (memory-order acquire-release))
                 old)
          (begin (%hwdr-tel! 0 1) mode-sym)
          (retry))))))

(def (http-weave-registered-modes) => :list
  (let ((snap (atomic-box-ref %registry-snapshot-box (memory-order acquire))))
    (hash-keys (cdr snap))))

(def (http-weave-mode-registered? (mode-sym : :symbol)) => :boolean
  (let ((snap (atomic-box-ref %registry-snapshot-box (memory-order acquire))))
    (if (hash-ref (cdr snap) mode-sym #f) #t #f)))

(def (lookup-http-weave-registered-payload req-obj)
  (if (not (hash-table? req-obj))
    (values #f #f)
    (let* ((snap (atomic-box-ref %registry-snapshot-box (memory-order acquire)))
           (ktbl (car snap))
           (mstr (hash-ref req-obj "mode" #f))
           (me   (and (string? mstr) (hash-ref ktbl mstr #f))))
      (if me
        (begin (%hwdr-tel! 1 1)
               (values (%weave-mode-entry-mode-sym (:- me %weave-mode-entry)) req-obj))
        (let lp ((ks (hash-keys req-obj)))
          (if (null? ks)
            (values #f #f)
            (let* ((k (car ks))
                   (v (and (string? k) (hash-ref req-obj k #f)))
                   (e (and (hash-table? v) (hash-ref ktbl k #f))))
              (if e
                (begin (%hwdr-tel! 1 1)
                       (values (%weave-mode-entry-mode-sym (:- e %weave-mode-entry)) v))
                (lp (cdr ks))))))))))

(def (probe-http-weave-registered-zero-gpu-ready? mode pl) => :boolean
  (if (not (symbol? mode)) #f
    (let* ((snap (atomic-box-ref %registry-snapshot-box (memory-order acquire)))
           (e    (hash-ref (cdr snap) mode #f)))
      (if e
        (begin (%hwdr-tel! 2 1)
               (if ((%weave-mode-entry-zero-gpu-fn (:- e %weave-mode-entry)) mode pl) #t #f))
        #f))))

(def (dispatch-http-weave-registered-ingress! (mode : :symbol) pl meta)
  (let* ((snap (atomic-box-ref %registry-snapshot-box (memory-order acquire)))
         (e    (hash-ref (cdr snap) mode #f)))
    (if e
      (begin (%hwdr-tel! 3 1)
             ((%weave-mode-entry-handler-fn (:- e %weave-mode-entry)) mode pl meta))
      (begin (%hwdr-tel! 4 1)
             (when (hash-table? meta) (hash-put! meta "ingress_mode" "unsupported"))
             (values "" "unsupported_jepa_cluster_mode" 0 0 0 meta)))))
