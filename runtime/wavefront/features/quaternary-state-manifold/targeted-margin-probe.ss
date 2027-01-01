;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/targeted-margin-probe
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Exact `1`-Threadgroup
;;;            Targeted `mg_lmhead_shortlist` `Tier-C` Margin Probe & Fail-Fast
;;;            Cross-Vocabulary Multi-Token Sequence Re-Anchorer (`< 260 LOC`).
;;;
;;; Zero new C11/Metal kernels: dispatches existing `mg_lmhead_shortlist` (`lib_slot 1`)
;;; on `1` threadgroup (`16` indexed rows vs `248,320`/`262,144` full vocab) with exact
;;; quantization (`Q4_0`, `Q6_K`, `Q8_0`, `FP16`) and `softcap` parity, plus `unwind-protect`
;;; zero-leak UMA scratch cleanup.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        "../../device-program.ss"
        "./func.ss")

(export
  (struct-out targeted-margin-probe-result)
  (struct-out cross-vocab-seq-verify-result)
  gpu-prog-find-lmhead-op-info
  gpu-prog-targeted-margin-release-bank!
  gpu-prog-pack-sibling-shortlist!
  gpu-prog-targeted-token-margin!
  gpu-prog-verify-cross-vocab-sequence!
  gpu-prog-verify-cross-vocab-sequence-aligned!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct targeted-margin-probe-result
  ((ok?             : :boolean)
   (mode            : :fixnum)   ; 0=fail-closed, 1=non-top1-single-row, 2=top1-block-sibling
   (target-tok      : :fixnum)
   (top1-tok        : :fixnum)
   (margin-milli    : :fixnum)
   (target-logit    : :flonum)
   (runner-logit    : :flonum)
   (tgs-dispatched  : :fixnum)
   (host-read-bytes : :fixnum))
  id: tao3k/kontinuum#targeted-margin-probe-result
  final: #t)

(defstruct cross-vocab-seq-verify-result
  ((verdict-sym          : :symbol)
   (min-margin-milli     : :fixnum)
   (tokens-total         : :fixnum)
   (tokens-checked       : :fixnum)
   (waves-saved          : :fixnum)
   (short-circuited?     : :boolean)
   (total-tgs-dispatched : :fixnum))
  id: tao3k/kontinuum#cross-vocab-seq-verify-result
  final: #t)

;; Inspect final `+mg-op-lm-head-argmax+` op descriptor on any compiled `gpu-program`.
;; Returns `#(b-h b-logits b-blk-val b-blk-idx b-out-tok b-out-val w-out tt V H f0-bits)` or `#f`.
(def (gpu-prog-find-lmhead-op-info prog)
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum))
        (op   (make-u32vector 40 0)))
    (let lp ((i (fx- nops 1)))
      (if (fx< i 0)
        #f
        (begin
          (gpu-prog-read-op prog i op)
          (if (fx= (u32vector-ref op 0) +mg-op-lm-head-argmax+)
            (vector (u32vector-ref op 1)  ; 0: b-h
                    (u32vector-ref op 2)  ; 1: b-logits
                    (u32vector-ref op 3)  ; 2: b-blk-val
                    (u32vector-ref op 4)  ; 3: b-blk-idx
                    (u32vector-ref op 5)  ; 4: b-out-tok
                    (u32vector-ref op 6)  ; 5: b-out-val
                    (u32vector-ref op 9)  ; 6: w-out
                    (u32vector-ref op 17) ; 7: tt (ggml dtype)
                    (u32vector-ref op 25) ; 8: V (vocab size)
                    (u32vector-ref op 26) ; 9: H (hidden size)
                    (u32vector-ref op 33)); 10: f0 (softcap IEEE-754 u32 bits)
            (lp (fx- i 1))))))))

;; Pack all intra-block sibling tokens `v in [b*W .. min(V, (b+1)*W)) \ {target-tok}`
;; into `sl-u32` (padded to a multiple of `16` slots with the first sibling so NO slot
;; ever equals `target-tok` or exceeds `V - 1`). Returns `(values n-siblings padded-len)`.
(def (gpu-prog-pack-sibling-shortlist!
       (sl-u32 : :u32vector) (target-tok : :fixnum)
       (vocab-size : :fixnum) (block-w : :fixnum))
  (let* ((blk-id  (fxquotient target-tok block-w))
         (b-start (fx* blk-id block-w))
         (b-end   (fxmin vocab-size (fx+ b-start block-w)))
         (cnt     0))
    (do ((t b-start (fx+ t 1))) ((fx>= t b-end))
      (unless (fx= t target-tok)
        (u32vector-set! sl-u32 cnt t)
        (set! cnt (fx+ cnt 1))))
    (if (fx<= cnt 0)
      (values 0 0)
      (let* ((pad-len (fx* (fxquotient (fx+ cnt 15) 16) 16))
             (pad-tok (u32vector-ref sl-u32 0)))
        (do ((j cnt (fx+ j 1))) ((fx>= j pad-len))
          (u32vector-set! sl-u32 j pad-tok))
        (values cnt pad-len)))))

;; Persistent grow-only scratch bank keyed by `prog` identity (zero struct ABI break).
;; Eliminates 3 per-call `MTLBuffer` alloc+free roundtrips, `O(nops)` op-info rescans,
;; host vector allocations, and ticket accumulation on repeated targeted margin probes.
;; Layout: `#(cap-pad cap-nb b-sl b-bv b-bi tape vals ot-v ov-v bvals bidxs sl-buf cached-nops cached-info cached-pso sl16)`.
(def +targeted-margin-scratch-banks+ (make-concurrent-table 16 eq? eq?-hash))

(def (gpu-prog-targeted-margin-release-bank! prog) => :void
  (let ((bnk (concurrent-table-ref +targeted-margin-scratch-banks+ prog #f)))
    (when (vector? bnk)
      (concurrent-table-delete! +targeted-margin-scratch-banks+ prog)
      (let ((bsl (:- (vector-ref bnk 2) :fixnum))
            (bbv (:- (vector-ref bnk 3) :fixnum))
            (bbi (:- (vector-ref bnk 4) :fixnum)))
        (when (fx>= bsl 0) (gpu-prog-free-buf! prog bsl))
        (when (fx>= bbv 0) (gpu-prog-free-buf! prog bbv))
        (when (fx>= bbi 0) (gpu-prog-free-buf! prog bbi)))))
  (void))

(def (%ensure-margin-bank! prog)
  (or (concurrent-table-ref +targeted-margin-scratch-banks+ prog #f)
      (let ((bnk (vector 0 0 -1 -1 -1
                         (make-u8vector 256 0) (make-f32vector 4 -1.0e30)
                         (make-u32vector 1 0) (make-f32vector 1 -1.0e30)
                         #f #f #f -1 #f -1 (make-u32vector 16 0))))
        (concurrent-table-set! +targeted-margin-scratch-banks+ prog bnk)
        bnk)))

(def (%cached-lmhead-op-info prog (bnk : :vector))
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum)))
    (if (and (fx= nops (:- (vector-ref bnk 12) :fixnum))
             (vector? (vector-ref bnk 13)))
      (vector-ref bnk 13)
      (let ((info (gpu-prog-find-lmhead-op-info prog)))
        (vector-set! bnk 12 nops)
        (vector-set! bnk 13 info)
        info))))

(def (%ensure-margin-dev-bufs! prog (bnk : :vector) (need-pad : :fixnum) (need-nb : :fixnum)) => :boolean
  (let ((cp (:- (vector-ref bnk 0) :fixnum))
        (cn (:- (vector-ref bnk 1) :fixnum)))
    (when (or (fx< cp need-pad) (fx< (:- (vector-ref bnk 2) :fixnum) 0))
      (let* ((old (:- (vector-ref bnk 2) :fixnum))
             (nc  (fxmax 64 need-pad))
             (nb  (gpu-prog-alloc-raw-buf! prog (fxmax 64 (fx* nc 4)) 0)))
        (when (fx>= old 0) (gpu-prog-free-buf! prog old))
        (vector-set! bnk 2 nb)
        (vector-set! bnk 0 (if (fx>= nb 0) nc 0))))
    (when (or (fx< cn need-nb)
              (fx< (:- (vector-ref bnk 3) :fixnum) 0)
              (fx< (:- (vector-ref bnk 4) :fixnum) 0))
      (let* ((obv (:- (vector-ref bnk 3) :fixnum))
             (obi (:- (vector-ref bnk 4) :fixnum))
             (nc  (fxmax 4 need-nb))
             (nbv (gpu-prog-alloc-raw-buf! prog (fxmax 64 (fx* nc 4)) 0))
             (nbi (if (fx>= nbv 0) (gpu-prog-alloc-raw-buf! prog (fxmax 64 (fx* nc 4)) 0) -1)))
        (when (fx>= obv 0) (gpu-prog-free-buf! prog obv))
        (when (fx>= obi 0) (gpu-prog-free-buf! prog obi))
        (vector-set! bnk 3 nbv)
        (vector-set! bnk 4 nbi)
        (vector-set! bnk 1 (if (and (fx>= nbv 0) (fx>= nbi 0)) nc 0))
        (when (fx> nc (f32vector-length (:- (vector-ref bnk 6) :f32vector)))
          (vector-set! bnk 6 (make-f32vector nc -1.0e30)))))
    (and (fx>= (:- (vector-ref bnk 2) :fixnum) 0)
         (fx>= (:- (vector-ref bnk 3) :fixnum) 0)
         (fx>= (:- (vector-ref bnk 4) :fixnum) 0))))

;; Dispatch `mg_lmhead_shortlist` (`lib_slot 1`) on `nb = padded-len / 16` threadgroups
;; (typically `nb = 1`!) without touching `prog`'s main `b-blk-val`/`b-blk-idx` buffers,
;; returning the maximum logit across all tokens in `sl-u32[0 .. padded-len-1]`.
(def (%dispatch-shortlist-max!
       prog (bnk : :vector) (info : :vector) (sl-u32 : :u32vector) (padded-len : :fixnum))
  (let* ((b-h  (:- (vector-ref info 0) :fixnum))
         (w0   (:- (vector-ref info 6) :fixnum))
         (tt   (:- (vector-ref info 7) :fixnum))
         (V    (:- (vector-ref info 8) :fixnum))
         (H    (:- (vector-ref info 9) :fixnum))
         (f0   (:- (vector-ref info 10) :fixnum))
         (nb   (fxmax 1 (fxquotient padded-len 16)))
         (pso0 (:- (vector-ref bnk 14) :fixnum))
         (pso  (if (fx>= pso0 0) pso0
                 (let ((p (:- (gpu-prog-resolve-pso! prog 1 "mg_lmhead_shortlist" -1 0 0 0 0) :fixnum)))
                   (when (fx>= p 0) (vector-set! bnk 14 p))
                   p))))
    (if (or (fx< pso 0) (not (%ensure-margin-dev-bufs! prog bnk padded-len nb)))
      (values #f -1.0e30 0)
      (let ((b-sl (:- (vector-ref bnk 2) :fixnum))
            (b-bv (:- (vector-ref bnk 3) :fixnum))
            (b-bi (:- (vector-ref bnk 4) :fixnum))
            (tape (:- (vector-ref bnk 5) :u8vector))
            (vals (:- (vector-ref bnk 6) :f32vector)))
        (gpu-prog-write-u32! prog b-sl 0 sl-u32 padded-len)
        (pack-gpu-dispatch-256b!
          tape 0 +dev-disp-tg+ pso nb 1 1 128 1 1
          (list (list 0 (bitwise-ior +dev-buf-weight+ w0))
                (list 1 (bitwise-ior +dev-buf-device+ b-h))
                (list 2 (bitwise-ior +dev-buf-device+ b-sl))
                (list 3 (bitwise-ior +dev-buf-device+ b-bv))
                (list 4 (bitwise-ior +dev-buf-device+ b-bi)))
          (list (list 5 padded-len) (list 6 V) (list 7 H)
                (list 8 1) (list 9 f0) (list 10 nb) (list 11 tt)))
        (let* ((tk (gpu-prog-submit-tape! prog tape 1 0))
               (wr (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
          (when (fx>= tk 0) (gpu-prog-release-tickets! prog))
          (if (not (fx= wr 0))
            (values #f -1.0e30 0)
            (begin
              (gpu-prog-read-f32! prog b-bv 0 vals nb)
              (let lp ((i 0) (mx -1.0e30))
                (if (fx>= i nb)
                  (values #t mx nb)
                  (let ((v (f32vector-ref vals i)))
                    (lp (fx+ i 1) (if (fl> v mx) v mx))))))))))))

;; Exact `1`-Threadgroup (`O(1)` LM-head workgroups!) targeted margin probe after a `B=1`
;; greedy forward wave (`mg_lmhead_argmax`, `write_l = 0`). Computes bit-exact
;; `margin(target-tok) = z[target-tok] - max_{v != target-tok} z[v]` in milli-nats:
;;   - Case 1 (`target-tok != out_tok`): 1 TG (`[target-tok x 16]`), `8 B` readback (`0` blk_val scan).
;;   - Case 2 (`target-tok == out_tok`): inter-block max from existing UMA `blk_val` (`0` extra GPU)
;;     combined with `<= 15` intra-block siblings in 1 TG (`mg_lmhead_shortlist`).
(def (gpu-prog-targeted-token-margin!
       prog (target-tok : :fixnum)
       last-lm-nb: (last-nb-opt : :fixnum := 0)) => targeted-margin-probe-result
  (let* ((bnk  (%ensure-margin-bank! prog))
         (info (%cached-lmhead-op-info prog bnk)))
    (if (not (vector? info))
      (make-targeted-margin-probe-result #f 0 target-tok -1 0 0.0 0.0 0 0)
      (let* ((V       (:- (vector-ref info 8) :fixnum))
             (b-bv    (:- (vector-ref info 2) :fixnum))
             (b-bi    (:- (vector-ref info 3) :fixnum))
             (b-otok  (:- (vector-ref info 4) :fixnum))
             (b-oval  (:- (vector-ref info 5) :fixnum))
             (nb      (if (fx> last-nb-opt 0) last-nb-opt (fxquotient (fx+ V 15) 16)))
             ;; Strictly adaptive block width matching whatever LM-head kernel populated `blk_val`
             ;; (e.g. `W = 8` for `mg_lmhead_q6k_nr2`, `W = 16` for `mg_lmhead_project`, `W = 64` for AMX).
             (block-w (fxmax 1 (fxquotient (fx+ V (fx- nb 1)) nb)))
             (ot-v    (:- (vector-ref bnk 7) :u32vector))
             (ov-v    (:- (vector-ref bnk 8) :f32vector)))
        (gpu-prog-read-u32! prog b-otok 0 ot-v 1)
        (gpu-prog-read-f32! prog b-oval 0 ov-v 1)
        (let* ((top1-tok (:- (u32vector-ref ot-v 0) :fixnum))
               (top1-val (f32vector-ref ov-v 0))
               (mode     (targeted-lmhead-margin-probe-mode target-tok top1-tok V block-w)))
          (cond
            ((fx= mode 0)
             (make-targeted-margin-probe-result #f 0 target-tok top1-tok 0 0.0 0.0 0 8))
            ((fx= mode 1)
             ;; Non-Top-1: `max_{v != target} z[v] == top1-val`. Evaluate ONLY `[target x 16]` (1 TG!).
             (let ((sl (:- (vector-ref bnk 15) :u32vector)))
               (do ((i 0 (fx+ i 1))) ((fx>= i 16))
                 (u32vector-set! sl i target-tok))
               (let-values (((ok? zt tgs) (%dispatch-shortlist-max! prog bnk info sl 16)))
                 (if (not ok?)
                   (make-targeted-margin-probe-result #f 1 target-tok top1-tok 0 0.0 top1-val 0 8)
                   (let ((milli (inexact->exact (round (fl* 1000.0 (fl- zt top1-val))))))
                     (make-targeted-margin-probe-result
                       #t 1 target-tok top1-tok milli zt top1-val tgs 12))))))
            (else
             ;; Top-1 winner (`target-tok == top1-tok`): combine inter-block `blk_val[b != b*]`
             ;; (double-guarded by `blk_idx[b] != target-tok`) with intra-block sibling shortlist
             ;; `Block(b*) \ {target-tok}` (`1` TG whenever `block-w <= 16`).
             (let* ((b-star (fxquotient target-tok block-w))
                    (bvals0 (vector-ref bnk 9))
                    (bvals  (if (and (f32vector? bvals0) (fx>= (f32vector-length bvals0) nb))
                              bvals0
                              (let ((v (make-f32vector nb -1.0e30))) (vector-set! bnk 9 v) v)))
                    (bidxs0 (vector-ref bnk 10))
                    (bidxs  (if (and (u32vector? bidxs0) (fx>= (u32vector-length bidxs0) nb))
                              bidxs0
                              (let ((v (make-u32vector nb 0))) (vector-set! bnk 10 v) v)))
                    (_rdv   (gpu-prog-read-f32! prog b-bv 0 bvals nb))
                    (_rdi   (gpu-prog-read-u32! prog b-bi 0 bidxs nb))
                    (m-out  (let lp ((b 0) (mx -1.0e30))
                              (if (fx>= b nb)
                                mx
                                (let ((v (f32vector-ref bvals b))
                                      (t (u32vector-ref bidxs b)))
                                  (lp (fx+ b 1)
                                      (if (and (not (fx= b b-star))
                                               (not (fx= t target-tok))
                                               (fl> v mx))
                                        v mx))))))
                    (sl-cap (fxmax 16 (fx* (fxquotient (fx+ block-w 15) 16) 16)))
                    (sl0    (vector-ref bnk 11))
                    (sl     (if (and (u32vector? sl0) (fx>= (u32vector-length sl0) sl-cap))
                              sl0
                              (let ((v (make-u32vector sl-cap 0))) (vector-set! bnk 11 v) v)))
                    (rd-blk (fx* nb 8)))
               (let-values (((n-sib pad-len) (gpu-prog-pack-sibling-shortlist! sl target-tok V block-w)))
                 (if (fx<= n-sib 0)
                   (let ((milli (inexact->exact (round (fl* 1000.0 (fl- top1-val m-out))))))
                     (make-targeted-margin-probe-result
                       #t 2 target-tok top1-tok milli top1-val m-out 0 (fx+ 8 rd-blk)))
                   (let-values (((ok? m-sib tgs) (%dispatch-shortlist-max! prog bnk info sl pad-len)))
                     (if (not ok?)
                       (make-targeted-margin-probe-result #f 2 target-tok top1-tok 0 top1-val m-out 0 (fx+ 8 rd-blk))
                       (let* ((runner (if (fl> m-sib m-out) m-sib m-out))
                              (milli  (inexact->exact (round (fl* 1000.0 (fl- top1-val runner))))))
                         (make-targeted-margin-probe-result
                           #t 2 target-tok top1-tok milli top1-val runner tgs
                           (fx+ 8 (fx+ rd-blk (fx* tgs 4)))))))))))))))))

(def (%seq-verdict-code->sym (code : :fixnum)) => :symbol
  (cond ((fx= code 1) 'mount-zero-gpu)
        ((fx= code 2) 'tie-reanchor-one-wave)
        ((fx= code 3) 'slash-byzantine)
        (else         'reject-drop)))

;; Generic fail-fast multi-token cross-vocabulary sequence verifier (`XVF-2`).
;; `step-probe-fn`: `(lambda (idx tok) -> (values ok? margin-milli tgs-dispatched))`
;; Executes step-by-step teacher-forcing, updating worst-case margin via Lean Law `XVF-2`
;; and immediately aborting remaining tokens as soon as `short-circuit?` fires (`waves-saved > 0`).
(def (gpu-prog-verify-cross-vocab-sequence!
       (token-ids : :list)
       (step-probe-fn : :procedure)
       eps-hw-milli:   (eps-hw : :fixnum := 15)
       max-tokens-cap: (max-cap : :fixnum := +kgs4-cross-vocab-max-tokens+))
  => cross-vocab-seq-verify-result
  (let ((n-tot (length token-ids)))
    (if (or (fx<= n-tot 0) (fx> n-tot max-cap))
      (make-cross-vocab-seq-verify-result 'reject-drop 0 n-tot 0 0 #f 0)
      (let lp ((xs token-ids) (idx 0) (has-prev? #f) (bmin +kgs4-margin-bias+) (tgs-acc 0))
        (if (null? xs)
          (let* ((vcode (cross-vocab-sequence-margin-verdict n-tot max-cap bmin eps-hw))
                 (mmin  (fx- bmin +kgs4-margin-bias+)))
            (make-cross-vocab-seq-verify-result
              (%seq-verdict-code->sym vcode) mmin n-tot idx (fx- n-tot idx) #f tgs-acc))
          (let-values (((ok? m-milli tgs) (step-probe-fn idx (:- (car xs) :fixnum))))
            (if (not ok?)
              (make-cross-vocab-seq-verify-result
                'reject-drop 0 n-tot idx (fx- n-tot idx) #f tgs-acc)
              (let* ((clamped (fxmax 0 (fx+ +kgs4-margin-bias+ m-milli)))
                     (packed  (cross-vocab-sequence-margin-step has-prev? bmin clamped eps-hw))
                     (next-bm (fxquotient packed 2))
                     (sc?     (fx= (fxand packed 1) 1))
                     (done-n  (fx+ idx 1))
                     (ntgs    (fx+ tgs-acc (:- tgs :fixnum))))
                (if sc?
                  (make-cross-vocab-seq-verify-result
                    'slash-byzantine (fx- next-bm +kgs4-margin-bias+)
                    n-tot done-n (fx- n-tot done-n) #t ntgs)
                  (lp (cdr xs) done-n #t next-bm ntgs))))))))))

;; Bidirectional cross-family template-whitespace aligned verifier (`BFL-1` + `XVF-2`).
;; Before verifying canonical UTF-8 `token-ids` (`lemma[0..n-1]`), aligns at most
;; `min(max-prefix-cap, 2)` receiver-native pure-whitespace formatting tokens (e.g.
;; Qwen3.5 ChatML leading `"\n"` before `"391"`) whenever the receiver predicts that
;; whitespace token with strict margin `> +2 * eps_hw`. NEVER skips any non-whitespace
;; token (`BFL-1a`).
;;   - `align-peek-fn`: `(lambda (pfx-idx) -> (values ok? top1-tok top1-text top1-margin-milli))`
;;   - `advance-prefix-fn`: `(lambda (pfx-idx top1-tok) -> ok?)`
;;   - `step-probe-fn`: `(lambda (idx tok) -> (values ok? margin-milli tgs-dispatched))`
;; Returns `(values cross-vocab-seq-verify-result prefix-aligned-count)`.
(def (gpu-prog-verify-cross-vocab-sequence-aligned!
       (token-ids : :list)
       (align-peek-fn : :procedure)
       (advance-prefix-fn : :procedure)
       (step-probe-fn : :procedure)
       eps-hw-milli:   (eps-hw : :fixnum := 15)
       max-tokens-cap: (max-cap : :fixnum := +kgs4-cross-vocab-max-tokens+)
       max-prefix-cap: (pfx-cap : :fixnum := +kgs4-template-ws-max-prefix+))
  (let ((n-tot (length token-ids)))
    (if (or (fx<= n-tot 0) (fx> n-tot max-cap))
      (values (make-cross-vocab-seq-verify-result 'reject-drop 0 n-tot 0 0 #f 0) 0)
      (let ((first-tok (:- (car token-ids) :fixnum))
            (eff-cap   (fxmin (fxmax 0 pfx-cap) +kgs4-template-ws-max-prefix+)))
        (let align-lp ((consumed 0))
          (if (fx>= consumed eff-cap)
            (values (gpu-prog-verify-cross-vocab-sequence!
                      token-ids step-probe-fn eps-hw-milli: eps-hw max-tokens-cap: max-cap)
                    consumed)
            (let-values (((ok? top1-tok top1-text top1-margin-milli) (align-peek-fn consumed)))
              (if (not ok?)
                (values (make-cross-vocab-seq-verify-result 'reject-drop 0 n-tot 0 0 #f 0) consumed)
                (let* ((matches0? (fx= (:- top1-tok :fixnum) first-tok))
                       (ws-only?  (and (string? top1-text)
                                       (token-text-pure-whitespace? (:- top1-text :string))))
                       (biased-m  (fxmax 0 (fx+ +kgs4-margin-bias+ (:- top1-margin-milli :fixnum))))
                       (act       (template-prefix-align-action
                                    consumed eff-cap matches0? ws-only? biased-m eps-hw)))
                  (if (fx= act 1)
                    (if (advance-prefix-fn consumed (:- top1-tok :fixnum))
                      (align-lp (fx+ consumed 1))
                      (values (make-cross-vocab-seq-verify-result 'reject-drop 0 n-tot 0 0 #f 0) consumed))
                    (values (gpu-prog-verify-cross-vocab-sequence!
                              token-ids step-probe-fn eps-hw-milli: eps-hw max-tokens-cap: max-cap)
                            consumed)))))))))))
