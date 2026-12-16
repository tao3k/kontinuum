;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Deterministic Reference Oracles for Coalesced Speculative
;;; Co-Execution, Blockwise Signed FWHT Hadamard Rotation, LoopCD-Hidden
;;; Contrastive Exit, Selective Final-Token Logits Compaction, and Fail-Closed
;;; NaN-Safe Masked Argmax (`models/oracles/spec-and-looped-oracles.ss`,
;;; `Kontinuum.Runtime.FanoutSpecCoexecAndCudaLoopedSelective`).
;;;
;;; Pure Scheme typed AOT module (zero C FFI) so every oracle compiles cleanly
;;; under both Yuanxu PBT mounts and AOT Actor-Fanout `kontinuum-serve`.

(import :tao3k/kontinuum/models/oracles/core-oracles)

(export oracle-power-of-two?
        oracle-fwht-args-valid?
        oracle-looped-cd-args-valid?
        oracle-spec-coexec-args-valid?
        oracle-masked-argmax-f32
        oracle-selective-logits-compact
        oracle-fwht-signed
        oracle-looped-cd-hidden
        oracle-spec-coexec-req
        oracle-spec-coexec-wave)

(def (oracle-power-of-two? n) => :boolean
  (if (and (fixnum? n) (fx> n 0) (fx= (fxand n (fx- n 1)) 0)) #t #f))

(def (oracle-fwht-args-valid? src signs block) => :boolean
  (if (and (vector? src)
           (oracle-power-of-two? block)
           (let ((w (vector-length src)))
             (and (fx> w 0)
                  (fx= (fxmodulo w block) 0)
                  (or (not signs)
                      (and (vector? signs) (fx>= (vector-length signs) w))))))
    #t #f))

(def (oracle-looped-cd-args-valid? s-final s-ref omega) => :boolean
  (if (and (vector? s-final)
           (vector? s-ref)
           (fx> (vector-length s-final) 0)
           (fx= (vector-length s-final) (vector-length s-ref))
           (real? omega)
           (finite? omega))
    #t #f))

(def (oracle-spec-coexec-args-valid? row-logits row-masks drafts cur-pos tpb base-step) => :boolean
  (if (and (vector? row-logits)
           (vector? row-masks)
           (vector? drafts)
           (fx> (vector-length row-logits) 0)
           (fx= (vector-length row-masks) (vector-length row-logits))
           (fixnum? cur-pos) (fx>= cur-pos 0)
           (fixnum? tpb) (fx> tpb 0)
           (fixnum? base-step) (fx>= base-step 0)
           (let ((r0 (vector-ref row-logits 0)))
             (and (or (f32vector? r0) (vector? r0))
                  (fx> (if (f32vector? r0) (f32vector-length r0) (vector-length r0)) 0))))
    #t #f))

;;; Fail-closed NaN-safe masked argmax matching C11 `kont_bitset_apply_and_argmax_f32`
;;; and CUDA `kont_cu_masked_argmax_f32_row`:
;;;   - `allowed-vec` is `#f` (all allowed) or a vector of booleans of length `V`.
;;;   - Non-finite logits (`NaN`, `+inf.0`, `-inf.0`) are skipped.
;;;   - Returns `-1` if no finite allowed logit exists (NEVER returns banned token `0`).
(def (oracle-masked-argmax-f32 logits allowed-mask)
  => :fixnum
  (unless (or (f32vector? logits) (vector? logits))
    (error "oracle-masked-argmax-f32: logits must be f32vector or vector" logits))
  (unless (or (not allowed-mask) (u8vector? allowed-mask) (vector? allowed-mask))
    (error "oracle-masked-argmax-f32: allowed-mask must be #f, u8vector, or vector" allowed-mask))
  (let* ((n (if (f32vector? logits) (f32vector-length logits) (vector-length logits)))
         (get-lv (if (f32vector? logits)
                   (lambda (i) (exact->inexact (f32vector-ref logits i)))
                   (lambda (i) (exact->inexact (vector-ref logits i)))))
         (ok-at? (cond
                   ((not allowed-mask) (lambda (_) #t))
                   ((u8vector? allowed-mask)
                    (lambda (i) (and (fx< i (u8vector-length allowed-mask))
                                     (not (fx= (u8vector-ref allowed-mask i) 0)))))
                   (else
                    (lambda (i) (and (fx< i (vector-length allowed-mask))
                                     (and (vector-ref allowed-mask i) #t)))))))
    (let lp ((v 0 :- :fixnum) (best -1 :- :fixnum) (best-val 0.0 :- :flonum))
      => :fixnum
      (if (fx>= v n)
        best
        (if (not (ok-at? v))
          (lp (fx+ v 1) best best-val)
          (let ((lv (get-lv v)))
            (if (or (not (finite? lv))
                    (and (fx>= best 0) (not (fl> lv best-val))))
              (lp (fx+ v 1) best best-val)
              (lp (fx+ v 1) v lv))))))))

;;; Selective final-token logits compaction (`compute_logits == 2`) reference oracle.
;;; Given `B` hidden rows (vector of row vectors) and `want-logits` (vector of booleans),
;;; returns `(values sel-idx-vec compact-rows-vec)` where `(vector-length compact-rows-vec) = K`
;;; and `compact-rows[k] = hidden-rows[sel-idx[k]]` in strictly increasing row order.
(def (oracle-selective-logits-compact (hidden-rows : :vector) (want-logits : :vector))
  (let ((B (vector-length hidden-rows)))
    (let lp ((b 0 :- :fixnum) (idxs '()) (rows '()))
      (if (fx>= b B)
        (values (list->vector (reverse idxs))
                (list->vector (reverse rows)))
        (if (and (fx< b (vector-length want-logits))
                 (vector-ref want-logits b))
          (lp (fx+ b 1)
              (cons b idxs)
              (cons (vector-ref hidden-rows b) rows))
          (lp (fx+ b 1) idxs rows))))))

;;; Exact blockwise signed FWHT Hadamard rotation matching C11 `kont_fwht_f32`,
;;; Apple Metal `kont_msl_looped_fwht_f32_0ulp`, and CUDA `kont_cu_fwht_signed_0ulp`.
;;; Forward (`inverse? = #f`): `dst = (1/sqrt(block)) * H * (signs * src)`.
;;; Inverse (`inverse? = #t`): `dst = signs * ((1/sqrt(block)) * H * src)`.
(def (oracle-fwht-signed (src : :vector) signs (block : :fixnum) (inverse? : :boolean))
  => :vector
  (unless (oracle-fwht-args-valid? src signs block)
    (error "oracle-fwht-signed: requires positive power-of-two block dividing non-empty src and compatible signs"
           (vector-length src) block))
  (let* ((width (vector-length src))
         (out (make-vector width 0.0))
         (inv-sqrt (/ 1.0 (sqrt (exact->inexact block)))))
    (let blk-lp ((base 0 :- :fixnum))
      (when (fx< base width)
        (let ((buf (make-vector block 0.0)))
          (let ld ((i 0 :- :fixnum))
            (when (fx< i block)
              (let* ((v0 (exact->inexact (vector-ref src (fx+ base i))))
                     (v (if (and (not inverse?) signs)
                          (fl* v0 (exact->inexact (vector-ref signs (fx+ base i))))
                          v0)))
                (vector-set! buf i v))
              (ld (fx+ i 1))))
          (let stage ((h 1 :- :fixnum))
            (when (fx< h block)
              (let grp ((i 0 :- :fixnum))
                (when (fx< i block)
                  (let pair ((j 0 :- :fixnum))
                    (when (fx< j h)
                      (let* ((u (vector-ref buf (fx+ i j)))
                             (v (vector-ref buf (fx+ i j h))))
                        (vector-set! buf (fx+ i j) (fl+ u v))
                        (vector-set! buf (fx+ i j h) (fl- u v)))
                      (pair (fx+ j 1))))
                  (grp (fx+ i (fx* h 2)))))
              (stage (fx* h 2))))
          (let st ((i 0 :- :fixnum))
            (when (fx< i block)
              (let* ((v0 (fl* (vector-ref buf i) inv-sqrt))
                     (v (if (and inverse? signs)
                          (fl* v0 (exact->inexact (vector-ref signs (fx+ base i))))
                          v0)))
                (vector-set! out (fx+ base i) v))
              (st (fx+ i 1)))))
        (blk-lp (fx+ base block))))
    out))

;;; Exact `LoopCD-Hidden` contrastive hidden-state exit + ratio-preserving RMS match
;;; matching C11 `kont_looped_cd_hidden_f32` and CUDA `kont_cu_looped_cd_hidden_0ulp`.
(def (oracle-looped-cd-hidden (s-final : :vector) (s-ref : :vector)
                              (omega : :flonum) (rms-match? : :boolean))
  => :vector
  (unless (oracle-looped-cd-args-valid? s-final s-ref omega)
    (error "oracle-looped-cd-hidden: requires equal non-empty vectors and finite omega"
           (vector-length s-final) (vector-length s-ref) omega))
  (let* ((H (vector-length s-final))
         (out (make-vector H 0.0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i H)
        (let ((sf (exact->inexact (vector-ref s-final i)))
              (sr (exact->inexact (vector-ref s-ref i))))
          (vector-set! out i (fl+ sf (fl* omega (fl- sf sr)))))
        (lp (fx+ i 1))))
    (when rms-match?
      (let* ((ss-sf (let lp ((i 0) (acc 0.0))
                      (if (fx>= i H) acc
                        (let ((v (exact->inexact (vector-ref s-final i))))
                          (lp (fx+ i 1) (fl+ acc (fl* v v)))))))
             (ss-ob (let lp ((i 0) (acc 0.0))
                      (if (fx>= i H) acc
                        (let ((v (vector-ref out i)))
                          (lp (fx+ i 1) (fl+ acc (fl* v v)))))))
             (hf (exact->inexact H))
             (sc (fl/ (sqrt (fl+ (fl/ ss-sf hf) 1e-6))
                      (sqrt (fl+ (fl/ ss-ob hf) 1e-6)))))
        (let sc-lp ((i 0 :- :fixnum))
          (when (fx< i H)
            (vector-set! out i (fl* (vector-ref out i) sc))
            (sc-lp (fx+ i 1))))))
    out))

;;; Pure-Scheme exact per-request speculative co-execution oracle:
;;;   - Applies pre-GPU fail-closed unsat check on `row-masks[0]`.
;;;   - Prunes `drafts` prefix against `[0..V-1]`, `eos`, and `row-masks[j]`.
;;;   - Verifies rows `0..eff-w` with exact newest-first `[y_{i-1}..y_0, hist]`
;;;     SplitMix64 keyed sampling (`oracle-sample-logits-ex`).
;;;   - Computes exact COW `keep-blks = ceil((cur-pos + accepted) / tpb)` and
;;;     winning SSM row offset (`accepted - 1`).
;;; Returns `#(accepted-vec eff-w keep-blks chosen-lps-vec unsat?)`.
(def (oracle-spec-coexec-req (row-logits : :vector)
                             (row-masks : :vector)
                             (drafts : :vector)
                             (cur-pos : :fixnum)
                             (tpb : :fixnum)
                             (eos : :fixnum)
                             (rev-hist : :list)
                             (temp : :flonum) (top-p : :flonum) (min-p : :flonum)
                             (top-k : :fixnum) (rep-p : :flonum) (pres-p : :flonum)
                             (freq-p : :flonum) seed (base-step : :fixnum))
  => :vector
  (unless (and (oracle-spec-coexec-args-valid? row-logits row-masks drafts cur-pos tpb base-step)
               (finite? temp) (finite? top-p) (finite? min-p))
    (error "oracle-spec-coexec-req: invalid speculative co-execution domain arguments"
           cur-pos tpb base-step))
  (let* ((r0 (vector-ref row-logits 0))
         (V (if (f32vector? r0) (f32vector-length r0) (vector-length r0)))
         (m0 (vector-ref row-masks 0))
         (mask-allows?
          (lambda (m tok)
            (cond
             ((not m) #t)
             ((u8vector? m) (and (fx>= tok 0) (fx< tok (u8vector-length m))
                                 (not (fx= (u8vector-ref m tok) 0))))
             (else (and (fx>= tok 0) (fx< tok (vector-length m))
                        (and (vector-ref m tok) #t))))))
         (mask-empty?
          (lambda (m)
            (and m
                 (let ((ml (if (u8vector? m) (u8vector-length m) (vector-length m))))
                   (let lp ((i 0))
                     (if (fx>= i ml)
                       #t
                       (if (mask-allows? m i) #f (lp (fx+ i 1)))))))))
         (to-u8mask
          (lambda (m)
            (cond
             ((not m) #f)
             ((u8vector? m) m)
             (else
              (let* ((ml (vector-length m))
                     (u (make-u8vector ml 0)))
                (let lp ((i 0))
                  (when (fx< i ml)
                    (u8vector-set! u i (if (vector-ref m i) 1 0))
                    (lp (fx+ i 1))))
                u))))))
    (if (mask-empty? m0)
      (vector (vector -1) 0 (fxquotient (fx+ cur-pos tpb -1) tpb) (vector 0.0) #t)
      (let* ((max-d (fxmin (vector-length drafts) (fx- (vector-length row-logits) 1)))
             (eff-w
              (let pr ((j 0 :- :fixnum))
                => :fixnum
                (if (fx>= j max-d)
                  j
                  (let ((dj (vector-ref drafts j)))
                    (if (or (fx< dj 0) (fx>= dj V)
                            (and (fx>= eos 0) (fx= dj eos))
                            (not (mask-allows? (vector-ref row-masks j) dj))
                            (mask-empty? (vector-ref row-masks (fx+ j 1))))
                      j
                      (pr (fx+ j 1))))))))
        (let lp ((i 0 :- :fixnum) (acc-rev '()) (lp-rev '()))
          (let* ((step-hist (let mk ((xs acc-rev) (tail rev-hist) (k 0) (out '()))
                              (cond
                               ((fx>= k 512) (reverse out))
                               ((pair? xs) (mk (cdr xs) tail (fx+ k 1) (cons (car xs) out)))
                               ((pair? tail) (mk '() (cdr tail) (fx+ k 1) (cons (car tail) out)))
                               (else (reverse out)))))
                 (res (oracle-sample-logits-ex
                        (vector-ref row-logits i)
                        (to-u8mask (vector-ref row-masks i))
                        step-hist '()
                        temp top-p min-p top-k rep-p pres-p freq-p
                        seed (fx+ base-step i) 0 #t))
                 (y-i (:- (vector-ref res 0) :fixnum))
                 (clp (vector-ref res 1))
                 (next-acc-rev (cons y-i acc-rev))
                 (next-lp-rev  (cons clp lp-rev)))
            (if (or (fx< y-i 0)
                    (and (fx>= eos 0) (fx= y-i eos))
                    (fx= i eff-w)
                    (not (fx= y-i (vector-ref drafts i))))
              (let* ((acc-vec (list->vector (reverse next-acc-rev)))
                     (acc-n (vector-length acc-vec))
                     (keep-blks (fxquotient (fx+ cur-pos acc-n tpb -1) tpb)))
                (vector acc-vec eff-w keep-blks (list->vector (reverse next-lp-rev)) #f))
              (lp (fx+ i 1) next-acc-rev next-lp-rev))))))))

;;; Multi-request coalesced speculative wave oracle: maps `oracle-spec-coexec-req`
;;; independently across all `R` requests, certifying pathwise batch invariance.
(def (oracle-spec-coexec-wave (req-specs : :vector)) => :vector
  (let* ((n (vector-length req-specs))
         (out (make-vector n #f)))
    (let lp ((r 0 :- :fixnum))
      (when (fx< r n)
        (let ((s (vector-ref req-specs r)))
          (unless (and (vector? s) (fx= (vector-length s) 16))
            (error "oracle-spec-coexec-wave: each request spec must be a 16-element vector" r))
          (vector-set! out r
            (oracle-spec-coexec-req
              (vector-ref s 0) (vector-ref s 1) (vector-ref s 2)
              (vector-ref s 3) (vector-ref s 4) (vector-ref s 5)
              (vector-ref s 6) (vector-ref s 7) (vector-ref s 8)
              (vector-ref s 9) (vector-ref s 10) (vector-ref s 11)
              (vector-ref s 12) (vector-ref s 13) (vector-ref s 14)
              (vector-ref s 15))))
        (lp (fx+ r 1))))
    out))
