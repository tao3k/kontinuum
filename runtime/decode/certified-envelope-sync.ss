;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 x Law 4 x Law 7 Prefix-Safe Incremental O(1) Certified Super32
;;; Envelope Sync Engine (`runtime/decode/certified-envelope-sync.ss`).
;;;
;;; Formal Proofs:
;;;   - `IncrementalEnvelopeAndDualSensorEntropySafety.lean` (Theorems IE-0,
;;;     IE-1a..IE-1d & `[RED-NEG-IE-1..2]`)
;;;   - `ics_incremental_envelope_dual_sensor_spec.qnt` (`LeanPoo.Quint.Runner`).
;;;
;;; Separates monotonic tail KV appends (O(1) 1-block tail range syncs and
;;; zero-dispatch intra-block epoch refreshes) from prefix-invalidating resets,
;;; rewinds, equal-length prompt overwrites, OOPP compactions, and manual KV
;;; write-epoch bumps (which ALWAYS fail closed into a full `[0 .. hist_end)`
;;; envelope rebuild).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO raw mutexes, ZERO globals.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        "device-program.ss")

(export
  u32-bits->f32-exact
  plan-incremental-env-sync
  certified-env-dispatch-range-1cb!
  CertifiedEnvelopeSync.)

(def (%pow2-fl (e : :fixnum)) => :flonum
  (let* ((neg? (fx< e 0))
         (ae   (if neg? (fx- 0 e) e)))
    (let lp ((k ae) (base (if neg? 0.5 2.0)) (acc 1.0))
      (if (fx<= k 0) acc
        (lp (arithmetic-shift k -1) (fl* base base)
            (if (fx= (bitwise-and k 1) 1) (fl* acc base) acc))))))

;; Pure IEEE-754 binary32 bit-pattern decoder for compiled attention `scale`.
(def (u32-bits->f32-exact (u : :integer)) => :flonum
  (let* ((sign (if (fx= (bitwise-and (arithmetic-shift u -31) 1) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift u -23) #xFF))
         (man  (bitwise-and u #x7FFFFF)))
    (cond
      ((fx= exp 0) 0.0)
      ((fx= exp #xFF) 1.0)
      (else (fl* sign (%pow2-fl (:- (- exp 127) :fixnum))
                 (fl+ 1.0 (fl/ (exact->inexact man) 8388608.0)))))))

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

;; Pure prefix-safe envelope synchronization planner (`Theorems IE-1a..IE-1d`).
;; Returns:
;;   - `'noop`                        when `hist-blks == 0` or already synced
;;   - `'full-rebuild`                on prefix-epoch mismatch, uninitialized
;;                                    `complete-blks == 0`, or rewind `indexed > pos0`
;;   - `(cons start-blk end-blk)`     for O(1) incremental tail-range sync
;;                                    `[complete-blks .. hist-blks)`
;;   - `'zero-dispatch-refresh`       when `complete-blks == hist-blks > 0` and
;;                                    only write/compaction epochs advanced on tail
(def (plan-incremental-env-sync
       (indexed-n-kv  : :fixnum)
       (pos0          : :fixnum)
       (cur-prefix-ep : :fixnum)
       (env-prefix-ep : :fixnum)
       (cur-write-ep  : :fixnum)
       (env-write-ep  : :fixnum)
       (cur-comp-ep   : :fixnum)
       (env-comp-ep   : :fixnum))
  (let* ((hist-blks     (if (fx> pos0 0) (fxarithmetic-shift-right pos0 5) 0))
         (complete-blks (if (fx> indexed-n-kv 0) (fxarithmetic-shift-right indexed-n-kv 5) 0)))
    (cond
      ((fx<= hist-blks 0)
       'noop)
      ((or (fx<= complete-blks 0)
           (not (fx= env-prefix-ep cur-prefix-ep))
           (fx> indexed-n-kv pos0))
       'full-rebuild)
      ((fx< complete-blks hist-blks)
       (cons complete-blks hist-blks))
      ((or (not (fx= env-write-ep cur-write-ep))
           (not (fx= env-comp-ep cur-comp-ep)))
       'zero-dispatch-refresh)
      (else
       'noop))))

;; Single-CB GPU envelope range builder (`kont_gqa_certified_env_range_f16`) over
;; blocks `[start-blk .. end-blk)` across all global layers in `layers`.
;; Each layer descriptor is read through caller-supplied zero-cycle accessors so
;; this module stays strictly acyclic below `certified-super32-driver.ss`.
(def (certified-env-dispatch-range-1cb!
       prog
       (p-env : :fixnum)
       (layers : :vector)
       (start-blk : :fixnum)
       (end-blk : :fixnum)
       (seq-len : :fixnum)
       (full? : :boolean)
       slot-k-bid slot-kmin-bid slot-kmax-bid
       slot-h-kv slot-head-dim slot-kv-cap slot-cap-blocks
       slot-on-synced!) => :boolean
  (let* ((nl     (vector-length layers))
         (cur-ep (gpu-prog-emuu-kv-write-epoch prog))
         (cur-cep (gpu-prog-emuu-kv-compaction-epoch prog))
         (cur-pep (gpu-prog-emuu-kv-prefix-epoch prog))
         (sb     (fxmax 0 start-blk)))
    (if (or (fx<= nl 0) (fx<= seq-len 0))
      #t
      (let ((tape (make-u8vector (fx* nl +dev-disp-bytes+) 0))
            (cnt  0))
        (do ((i 0 (fx+ i 1))) ((fx>= i nl))
          (let* ((s       (vector-ref layers i))
                 (kv-cap  (:- (slot-kv-cap s) :fixnum))
                 (cap-b   (:- (slot-cap-blocks s) :fixnum))
                 (eff-len (fxmin seq-len kv-cap))
                 (max-nb  (fxquotient (fx+ eff-len 31) 32))
                 (eb      (if (fx> end-blk 0) (fxmin end-blk max-nb) max-nb))
                 (n-span  (fxmax 0 (fx- eb sb))))
            (when (fx> n-span 0)
              (let ((h-kv (:- (slot-h-kv s) :fixnum))
                    (dim  (:- (slot-head-dim s) :fixnum)))
                (pack-gpu-dispatch-256b!
                  tape cnt +dev-disp-tg+ p-env n-span h-kv 1 128 1 1
                  `((0 ,(%h-dev (:- (slot-k-bid s) :fixnum)))
                    (1 ,(%h-dev (:- (slot-kmin-bid s) :fixnum)))
                    (2 ,(%h-dev (:- (slot-kmax-bid s) :fixnum))))
                  `((3 ,(u32s->u8v-le (list h-kv eff-len dim kv-cap)))
                    (4 ,(u32s->u8v-le (list eb cap-b sb 0)))))
                (set! cnt (fx+ cnt 1))
                (slot-on-synced! s full? n-span eff-len cur-ep cur-cep cur-pep)))))
        (if (fx= cnt 0)
          #t
          (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
            (if (< tk 0)
              #f
              (let ((rc (gpu-prog-wait-ticket! prog tk)))
                (gpu-prog-release-tickets! prog)
                (= rc 0)))))))))

(.def CertifiedEnvelopeSync.
  feature-name:        'certified-super32-prefix-safe-incremental-envelope-sync
  implementation-name: 'dual-epoch-monotonic-tail-range-and-zero-dispatch-refresh
  zero-ulp-exact?:     #t
  .plan-sync:          plan-incremental-env-sync
  .dispatch-range!:    certified-env-dispatch-range-1cb!)
