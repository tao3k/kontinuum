;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 x Law 4 x Law 7 Prefix-Safe Incremental O(1) Certified Super32
;;; Envelope Sync Engine (`runtime/wavefront/certified-envelope-sync.ss`).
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
                 f32->u32-bits u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 cert-effective-super32-eps-mass
                 cert-effective-super32-z-alpha
                 cert-topology-adapted-eps-mass)
        "device-program.ss")

(export
  u32-bits->f32-exact
  plan-incremental-env-sync
  plan-prefix-floor-env-sync
  certified-wave-ctrl-total-words
  certified-write-wave-ctrl-cert-table!
  certified-upload-org-anchors-mask!
  certified-upload-org-excludes-mask!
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

;; Law 22 Monotonic Prefix-Floor Envelope Sync Planner (`Theorems PF-1a..1c`):
;; Preserves `[0 .. floor(min(indexed-n-kv, valid-prefix-floor, pos0)/32))`
;; across non-destructive `BPAT` tree compactions and cursor rewinds (`full_env_delta = 0`),
;; while failing closed (`'full-rebuild`) on `safe-blks == 0` or `prefix-epoch` mismatch.
(def (plan-prefix-floor-env-sync
       (indexed-n-kv       : :fixnum)
       (valid-prefix-floor : :fixnum)
       (pos0               : :fixnum)
       (cur-prefix-ep      : :fixnum)
       (env-prefix-ep      : :fixnum)
       (cur-write-ep       : :fixnum)
       (env-write-ep       : :fixnum)
       (cur-comp-ep        : :fixnum)
       (env-comp-ep        : :fixnum))
  (let* ((hist-blks (if (fx> pos0 0) (fxarithmetic-shift-right pos0 5) 0))
         (safe-toks (fxmax 0 (fxmin (fxmin indexed-n-kv valid-prefix-floor) pos0)))
         (safe-blks (fxarithmetic-shift-right safe-toks 5))
         (safe-end  (fxarithmetic-shift-left safe-blks 5)))
    (cond
      ((fx<= hist-blks 0)
       'noop)
      ((or (fx<= safe-blks 0)
           (not (fx= env-prefix-ep cur-prefix-ep)))
       'full-rebuild)
      ((fx< safe-blks hist-blks)
       (cons safe-blks hist-blks))
      ((or (fx> indexed-n-kv safe-end)
           (not (fx= env-write-ep cur-write-ep))
           (not (fx= env-comp-ep cur-comp-ep)))
       'zero-dispatch-refresh)
      (else
       'noop))))

;; Zero-Recompile In-Place GPU Certificate Morphing (`Theorem ZM-1a/1b`):
;; `wave_ctrl` layout (`8 + 2 * n_global` `u32` words):
;;   `[0..3]`: `[pos0, hist_blks, B, seq_len]`
;;   `[4..7]`: `[base_eps_u32, base_z_u32, cert_flags, cert_epoch]`
;;   `[8 + 2*i .. 9 + 2*i]`: per-layer Theorem C-13 `(eff_eps_u32, z_alpha_u32)`.
(def (certified-wave-ctrl-total-words (n-layers : :fixnum)) => :fixnum
  (fx+ 8 (fx* 2 (fxmax 1 n-layers))))

(def (certified-write-wave-ctrl-cert-table!
       prog
       (wave-ctrl-buf-id : :fixnum)
       (wave-ctrl-u32 : :u32vector)
       cert
       (n-total-layers : :fixnum)
       (has-recurrent? : :boolean)
       (layers : :vector)
       (cert-epoch : :fixnum)
       (allow-skip? : :boolean)
       slot-scale-f32 slot-head-dim) => :void
  (when (fx>= wave-ctrl-buf-id 0)
    (let* ((nl      (vector-length layers))
           (tot-w   (certified-wave-ctrl-total-words nl))
           (base-ep (if allow-skip? (cert-effective-super32-eps-mass cert) 0.0))
           (z-alp   (if allow-skip? (cert-effective-super32-z-alpha cert) 1.0e9))
           (uses?   (and allow-skip? (fl> base-ep 0.0) (fl< z-alp 1.0e5)))
           (za-u32  (f32->u32-bits (if uses? z-alp 1.0e9))))
      (u32vector-set! wave-ctrl-u32 4 (f32->u32-bits (if uses? base-ep 0.0)))
      (u32vector-set! wave-ctrl-u32 5 za-u32)
      (u32vector-set! wave-ctrl-u32 6 (if uses? 1 0))
      (u32vector-set! wave-ctrl-u32 7 (fxand cert-epoch #xFFFFFFFF))
      (do ((i 0 (fx+ i 1))) ((fx>= i nl))
        (let* ((s     (vector-ref layers i))
               (ep-l  (if uses?
                        (cert-topology-adapted-eps-mass
                          cert n-total-layers nl has-recurrent?
                          (:- (slot-scale-f32 s) :flonum)
                          (:- (slot-head-dim s) :fixnum))
                        0.0))
               (w-off (fx+ 8 (fx* 2 i))))
          (u32vector-set! wave-ctrl-u32 w-off (f32->u32-bits ep-l))
          (u32vector-set! wave-ctrl-u32 (fx+ w-off 1) za-u32)))
      (when (fx= nl 0)
        (u32vector-set! wave-ctrl-u32 8 0)
        (u32vector-set! wave-ctrl-u32 9 za-u32))
      (gpu-prog-write-u32! prog wave-ctrl-buf-id 0 wave-ctrl-u32 tot-w)))
  (void))

;; Upload `OrgContext` / `ISO GQL` Causal-Star anchor block bitmask onto each global layer.
(def (certified-upload-org-anchors-mask!
       prog
       (layers : :vector)
       (anchor-blocks : :list)
       slot-anchor-words slot-cap-blocks slot-anchor-mask-bid slot-set-count!) => :fixnum
  (let ((total 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length layers)))
      (let* ((s    (vector-ref layers i))
             (aw   (:- (slot-anchor-words s) :fixnum))
             (capb (:- (slot-cap-blocks s) :fixnum))
             (bid  (:- (slot-anchor-mask-bid s) :fixnum))
             (mask (make-u32vector aw 0))
             (cnt  0))
        (for-each
          (lambda (blk)
            (when (and (fixnum? blk) (fx>= blk 0) (fx< blk capb))
              (let* ((wi  (fxarithmetic-shift-right blk 5))
                     (bit (fxarithmetic-shift-left 1 (fxand blk 31)))
                     (old (u32vector-ref mask wi)))
                (when (fx= (fxand old bit) 0)
                  (u32vector-set! mask wi (fxior old bit))
                  (set! cnt (fx+ cnt 1))))))
          anchor-blocks)
        (gpu-prog-write-u32! prog bid 0 mask aw)
        (slot-set-count! s cnt)
        (set! total cnt)))
    total))

;; Upload Law 9C hardware `exclude_mask` into the upper half `[aw .. 2*aw)` (byte offset `aw * 4`)
;; of `anchor_mask_bid`, strictly disjoint from `anchor_mask[0 .. aw)` (`Theorem EX-1a`).
(def (certified-upload-org-excludes-mask!
       prog
       (layers : :vector)
       (exclude-blocks : :list)
       slot-anchor-words slot-cap-blocks slot-anchor-mask-bid) => :fixnum
  (let ((total 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length layers)))
      (let* ((s    (vector-ref layers i))
             (aw   (:- (slot-anchor-words s) :fixnum))
             (capb (:- (slot-cap-blocks s) :fixnum))
             (bid  (:- (slot-anchor-mask-bid s) :fixnum))
             (mask (make-u32vector aw 0))
             (cnt  0))
        (for-each
          (lambda (blk)
            (when (and (fixnum? blk) (fx>= blk 0) (fx< blk capb))
              (let* ((wi  (fxarithmetic-shift-right blk 5))
                     (bit (fxarithmetic-shift-left 1 (fxand blk 31)))
                     (old (u32vector-ref mask wi)))
                (when (fx= (fxand old bit) 0)
                  (u32vector-set! mask wi (fxior old bit))
                  (set! cnt (fx+ cnt 1))))))
          exclude-blocks)
        (gpu-prog-write-u32! prog bid (fx* aw 4) mask aw)
        (set! total cnt)))
    total))

;; Single-CB GPU envelope range builder (`kont_gqa_certified_env_range_f16`) over
;; blocks `[start-blk .. end-blk)` across all global layers in `layers`.
;; Each layer descriptor is read through caller-supplied zero-cycle accessors so
;; this module stays strictly acyclic below `certified-super32-driver.ss`.
(def (certified-env-dispatch-range-1cb!
       prog
       (p-env : :fixnum)
       (wave-ctrl-bid : :fixnum)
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
                    (2 ,(%h-dev (:- (slot-kmax-bid s) :fixnum)))
                    (3 ,(%h-dev wave-ctrl-bid)))
                  `((4 ,(u32s->u8v-le (list h-kv eff-len dim kv-cap)))
                    (5 ,(u32s->u8v-le (list eb cap-b sb 0)))))
                (set! cnt (fx+ cnt 1))
                (slot-on-synced! s full? n-span eff-len cur-ep cur-cep cur-pep)))))
        (if (fx= cnt 0)
          #t
          (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
            (if (< tk 0)
              #f
              (let ((rc (gpu-prog-wait-ticket! prog tk)))
                (gpu-prog-release-tickets! prog)
                (when (= rc 0)
                  (let ((synced-end (fxarithmetic-shift-left (fxarithmetic-shift-right seq-len 5) 5)))
                    (gpu-prog-set-emuu-kv-valid-prefix-floor! prog synced-end)))
                (= rc 0)))))))))

(.def CertifiedEnvelopeSync.
  feature-name:        'certified-super32-prefix-safe-incremental-envelope-sync
  implementation-name: 'dual-epoch-monotonic-tail-range-and-zero-dispatch-refresh
  zero-ulp-exact?:     #t
  .plan-sync:          plan-incremental-env-sync
  .plan-prefix-floor:  plan-prefix-floor-env-sync
  .dispatch-range!:    certified-env-dispatch-range-1cb!)
