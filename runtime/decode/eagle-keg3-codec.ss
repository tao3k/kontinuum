;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `KEG3` Compact 1-Layer EAGLE-3 Binary Weight Codec, Unified-Memory Budget
;;; Guard (`<= 110 MiB`), Model-Blind Hidden Tap Discovery, and Zero-Copy `72 KiB`
;;; `18K FR-Spec` Shortlist Builder (`runtime/decode/eagle-keg3-codec.ss`,
;;; ADR-0246 Campaign 3, `REQ-SEB-6..8`).
;;;
;;; Strictly ZERO C/FFI, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw locks.

(import "device-program.ss")

(export
  +eagle-max-extra-ram-bytes+
  +eagle-frspec-max-entries+
  +eagle-frspec-freq-cap+
  +eagle-frspec-ctx-cap+
  +eagle-max-tap-rows+
  +eagle-state-pool-slots+
  +eagle-keg3-magic+
  +eagle-keg3-header-bytes+
  +eagle-dt-q4-0+
  +eagle-dt-q8-0+
  +eagle-dt-q6-k+
  (struct-out eagle-hidden-taps)
  eagle-read-u32-le
  eagle-qrow-bytes
  eagle-keg3-payload-bytes
  eagle-budget-admissible?
  eagle-frspec-pso-name
  discover-eagle-hidden-taps
  eagle-build-frspec-ids-u32)

(def +eagle-max-extra-ram-bytes+ 115343360) ;; 110 MiB hard unified-memory cap (`REQ-SEB-8`)
(def +eagle-frspec-max-entries+      18432) ;; 16,384 frequent + 2,048 live context (`72 KiB`)
(def +eagle-frspec-freq-cap+         16384)
(def +eagle-frspec-ctx-cap+           2048)
(def +eagle-max-tap-rows+               16)
(def +eagle-state-pool-slots+            8)
(def +eagle-keg3-magic+          #x3347454B) ;; "KEG3" little-endian
(def +eagle-keg3-header-bytes+          32)

;; Wire dtype constants matching `device-program.ss` / GGUF
(def +eagle-dt-q4-0+  2)
(def +eagle-dt-q8-0+  8)
(def +eagle-dt-q6-k+ 14)

(def (eagle-read-u32-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref u off)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 3)) 24)))

(def (eagle-qrow-bytes (k : :fixnum) (qtype : :fixnum)) => :fixnum
  (let ((nb (fxquotient k 32)))
    (cond ((fx= qtype +eagle-dt-q4-0+) (fx* nb 18))
          ((fx= qtype +eagle-dt-q8-0+) (fx* nb 34))
          (else 0))))

;; Exact payload byte size (excluding 32 B header) for a `KEG3` 1-layer EAGLE-3 head:
;;   `W_fc[H, 3H]`, `W_in[H, 2H]`, `W_norm1[H] (f32)`,
;;   `W_gate[Id, H]`, `W_up[Id, H]`, `W_down[H, Id]`, `W_out_norm[H] (f32)`.
(def (eagle-keg3-payload-bytes (H : :fixnum) (I-d : :fixnum) (qtype : :fixnum)) => :fixnum
  (if (or (fx<= H 0) (fx<= I-d 0) (not (fx= (fxmodulo H 32) 0)) (not (fx= (fxmodulo I-d 32) 0))
          (and (not (fx= qtype +eagle-dt-q4-0+)) (not (fx= qtype +eagle-dt-q8-0+))))
    0
    (+ (* H (eagle-qrow-bytes (* 3 H) qtype))
       (* H (eagle-qrow-bytes (* 2 H) qtype))
       (* H 4)
       (* I-d (eagle-qrow-bytes H qtype))
       (* I-d (eagle-qrow-bytes H qtype))
       (* H (eagle-qrow-bytes I-d qtype))
       (* H 4))))

(def (eagle-budget-admissible? (draft-weight-bytes : :fixnum)
                               (workspace-bytes : :fixnum := 262144)) => :boolean
  (and (fx>= draft-weight-bytes 0)
       (fx>= workspace-bytes 0)
       (<= (+ draft-weight-bytes workspace-bytes) +eagle-max-extra-ram-bytes+)))

(defstruct eagle-hidden-taps
  ((supported?    : :boolean)
   (vocab-size    : :fixnum)
   (hidden-dim    : :fixnum)
   (lm-wid        : :fixnum)
   (lm-in-bid     : :fixnum)
   (lm-dtype      : :fixnum)
   (lm-softcap    : :fixnum) ;; raw u32 bits of float softcap from LM_HEAD op
   (embed-wid     : :fixnum)
   (embed-out-bid : :fixnum)
   (embed-dtype   : :fixnum)
   (embed-scale   : :fixnum) ;; raw u32 bits of float scale from EMBED op
   (n-layers      : :fixnum)
   (tap-lo-op     : :fixnum)
   (tap-lo-bid    : :fixnum)
   (tap-mid-op    : :fixnum)
   (tap-mid-bid   : :fixnum)
   (tap-hi-op     : :fixnum)
   (tap-hi-bid    : :fixnum))
  transparent: #t
  final: #t)

(def (eagle-frspec-pso-name (dt : :fixnum))
  (cond ((fx= dt +eagle-dt-q4-0+) "mg_eagle_frspec_q4_0_b1")
        ((fx= dt +eagle-dt-q6-k+) "mg_eagle_frspec_q6_k_b1")
        ((fx= dt +eagle-dt-q8-0+) "mg_eagle_frspec_q8_0_b1")
        (else #f)))

;; Model-blind scan of compiled `gpu-program` to locate `(h_{L/3}, h_{2L/3}, h_L)`
;; residual taps, `EMBED` (with dtype & scale), and zero-copy target `W_lm`.
(def (discover-eagle-hidden-taps prog) => eagle-hidden-taps
  (let* ((nops (gpu-prog-op-count prog))
         (v    (make-u32vector 40 0))
         (embed-wid -1) (embed-out -1) (embed-dt 0) (embed-sc #x3F800000)
         (lm-wid -1) (lm-in -1) (lm-dt -1) (lm-sc 0)
         (V 0) (H 0)
         (res-ops '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)))
        (cond
          ((fx= k +mg-op-embed+)
           (set! embed-wid (u32vector-ref v 9))
           (set! embed-out (u32vector-ref v 1))
           (set! embed-dt  (u32vector-ref v 17))
           (set! embed-sc  (u32vector-ref v 33))
           (when (fx= H 0) (set! H (u32vector-ref v 25))))
          ((fx= k +mg-op-lm-head-argmax+)
           (set! lm-wid (u32vector-ref v 9))
           (set! lm-in  (u32vector-ref v 1))
           (set! lm-dt  (u32vector-ref v 17))
           (set! V      (u32vector-ref v 25))
           (set! H      (u32vector-ref v 26))
           (set! lm-sc  (u32vector-ref v 33)))
          ((or (fx= k +mg-op-rmsnorm-add+)
               (fx= k +mg-op-merge-norm-scale+)
               (fx= k +mg-op-residual-add+)
               (fx= k +mg-op-hc-post-inject+))
           ;; Residual output slot: `b2=op[3]` for merge-norm-scale, `b1=op[2]` for rmsnorm-add, `b0=op[1]` else
           (let ((out-b (cond ((fx= k +mg-op-merge-norm-scale+) (u32vector-ref v 3))
                              ((fx= k +mg-op-rmsnorm-add+)      (u32vector-ref v 2))
                              (else                              (u32vector-ref v 1)))))
             (when (and (fx>= out-b 0) (fx< out-b #x80000000))
               (set! res-ops (cons (cons i out-b) res-ops))))))))
    (let* ((ordered (reverse res-ops))
           (nr      (length ordered))
           (pick    (lambda (num den)
                      (if (fx= nr 0)
                        (cons -1 lm-in)
                        (list-ref ordered (fxmin (fx- nr 1) (fxquotient (fx* nr num) den))))))
           (lo  (pick 1 3))
           (mid (pick 2 3))
           (hi  (if (fx> nr 0) (list-ref ordered (fx- nr 1)) (cons (fxmax 0 (fx- nops 2)) lm-in)))
           (ok? (and (fx>= lm-wid 0) (fx>= lm-in 0) (fx> V 0) (fx> H 0)
                     (and (eagle-frspec-pso-name lm-dt) #t))))
      (make-eagle-hidden-taps
        ok? V H lm-wid lm-in lm-dt lm-sc embed-wid embed-out embed-dt embed-sc
        (fxmax 1 (fxquotient nr 2))
        (car lo) (cdr lo) (car mid) (cdr mid) (car hi) (cdr hi)))))

;; Build a deduplicated `u32vector` of at most `max-k <= 18,432` token IDs:
;;   1. Up to `2,048` most-recent unique live prompt/turn tokens (`ctx-toks`);
;;   2. Optional corpus Frequency-Ranked token IDs (`freq-table`, covering high-ID
;;      English/Chinese/code subwords across the entire `0 .. V-1` vocab!);
;;   3. Backfill remainder with lowest-ID vocabulary tokens `0 .. V-1`.
;; Returns `(values ids-u32 count)`.
(def (eagle-build-frspec-ids-u32 (vocab-size : :fixnum)
                                 (ctx-toks : :t := '())
                                 (max-k : :fixnum := +eagle-frspec-max-entries+)
                                 (freq-table : :t := #f))
  (let* ((cap  (fxmin vocab-size (fxmin max-k +eagle-frspec-max-entries+)))
         (out  (make-u32vector cap 0))
         (seen (make-hash-table-eqv))
         (n    0)
         (push! (lambda (tid)
                  (when (and (fx< n cap) (fx>= tid 0) (fx< tid vocab-size)
                             (not (hash-get seen tid)))
                    (hash-put! seen tid #t)
                    (u32vector-set! out n tid)
                    (set! n (fx+ n 1))))))
    (cond
      ((s32vector? ctx-toks)
       (let* ((len (s32vector-length ctx-toks))
              (lo  (fxmax 0 (fx- len (fx* +eagle-frspec-ctx-cap+ 4)))))
         (let lp ((i (fx- len 1)))
           (when (and (fx>= i lo) (fx< n +eagle-frspec-ctx-cap+))
             (push! (s32vector-ref ctx-toks i))
             (lp (fx- i 1))))))
      ((pair? ctx-toks)
       (let ((rev (reverse ctx-toks)))
         (let lp ((xs rev))
           (when (and (pair? xs) (fx< n +eagle-frspec-ctx-cap+))
             (push! (:- (car xs) :fixnum))
             (lp (cdr xs)))))))
    ;; 2. Frequency-ranked vocabulary table (`u32vector`, `s32vector`, or list)
    (cond
      ((u32vector? freq-table)
       (let ((flen (u32vector-length freq-table)))
         (let lp ((i 0)) (when (and (fx< n cap) (fx< i flen)) (push! (u32vector-ref freq-table i)) (lp (fx+ i 1))))))
      ((s32vector? freq-table)
       (let ((flen (s32vector-length freq-table)))
         (let lp ((i 0)) (when (and (fx< n cap) (fx< i flen)) (push! (s32vector-ref freq-table i)) (lp (fx+ i 1))))))
      ((pair? freq-table)
       (let lp ((xs freq-table)) (when (and (fx< n cap) (pair? xs)) (push! (:- (car xs) :fixnum)) (lp (cdr xs))))))
    ;; 3. Backfill remainder with sequential IDs `0 .. V-1`
    (let lp ((tid 0))
      (when (and (fx< n cap) (fx< tid vocab-size))
        (push! tid)
        (lp (fx+ tid 1))))
    (values out n)))
