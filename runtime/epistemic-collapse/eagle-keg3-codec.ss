;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `KEG3` Compact 1-Layer EAGLE-3 Binary Weight Codec, Unified-Memory Budget
;;; Guard (`<= 110 MiB`), Model-Blind Hidden Tap Discovery, and Zero-Copy `72 KiB`
;;; `18K FR-Spec` Shortlist Builder (`runtime/epistemic-collapse/eagle-keg3-codec.ss`,
;;; ADR-0246, `REQ-SEB-6..8`).
;;;
;;; Strictly ZERO C/FFI, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .def .@ .call .cc)
        :tao3k/kontinuum/runtime/wavefront/device-program)

(export
  +eagle-max-extra-ram-bytes+
  +eagle-frspec-max-entries+
  +eagle-frspec-freq-cap+
  +eagle-frspec-ctx-cap+
  +eagle-max-tap-rows+
  +eagle-state-pool-slots+
  +eagle-draft-kv-max-seq+
  +eagle-draft-kv-tree-slots+
  +eagle-max-rollout-steps+
  +eagle-keg3-magic+
  +eagle-keg3-header-bytes+
  +eagle-flag-direct-2h-qkv+
  +eagle-flag-lowrank-bottleneck+
  +eagle-dt-q4-0+
  +eagle-dt-q8-0+
  +eagle-dt-q6-k+
  (struct-out eagle-hidden-taps)
  (struct-out eagle-keg3-header)
  eagle-read-u32-le
  eagle-qrow-bytes
  eagle-keg3-payload-bytes
  eagle-draft-kv-bytes
  eagle-keg3-file-bytes
  eagle-keg3-extract-frspec-u32
  eagle-keg3-parse-header
  eagle-budget-admissible?
  eagle-frspec-pso-name
  discover-eagle-hidden-taps
  discover-eagle-output-norm
  eagle-build-frspec-ids-u32
  compile-eagle-rollout-plan
  EagleRolloutTopologyBase.
  EagleNarrowProbeTopology.
  EagleBushyProseTopology.
  EagleBalancedBranchTopology.
  EagleDeepSpineTopology.
  EagleEntropyTopologyPolicy.)

(def +eagle-max-extra-ram-bytes+ 115343360) ;; 110 MiB hard unified-memory cap (`REQ-SEB-8`)
(def +eagle-frspec-max-entries+      18432) ;; 16,384 frequent + 2,048 live context (`72 KiB`)
(def +eagle-frspec-freq-cap+         16384)
(def +eagle-frspec-ctx-cap+           2048)
(def +eagle-max-tap-rows+                64) ;; captures all <=64 prompt/verify rows (`1.875 MiB` @ H=2560)
(def +eagle-state-pool-slots+            16) ;; tree draft hidden-state pool slots
(def +eagle-draft-kv-max-seq+          4096) ;; grounded prefix Draft KV capacity
(def +eagle-draft-kv-tree-slots+         16) ;; scratch tree-branch Draft KV slots (`max_seq .. max_seq+15`)
(def +eagle-max-rollout-steps+           12) ;; max steps in one 1-CB GPU rollout (1 root + up to 11 edges)
(def +eagle-keg3-magic+          #x3347454B) ;; "KEG3" little-endian
(def +eagle-keg3-header-bytes+           48) ;; canonical 1-Layer GQA Attention + SwiGLU + FR-Spec header
(def +eagle-flag-direct-2h-qkv+           1) ;; bit 0: official EAGLE-3 direct-2H QKV (`norm_emb`/`norm_hid` folded)
(def +eagle-flag-lowrank-bottleneck+      2) ;; bit 1: low-rank residual bottleneck (`R = n_q * hd`, `~2.5-6.2M` params)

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

;; Exact weight payload byte size (excluding 48 B header & trailing FR-Spec table)
;; for the 1-Layer Causal GQA Self-Attention + SwiGLU EAGLE-3 draft head:
;;   - `flags & 1 == 0` (`in_proj` layout): `W_fc[H,3H]`, `W_in[H,2H]`, `W_norm_attn[H]`,
;;     `W_qkv[qkv_dim,H]`, `W_o[H,q_dim]`, `W_norm_ffn[H]`, `W_gate/up/down`, `W_norm_out[H]`.
;;   - `flags & 1 == 1` (official `direct-2H` layout): `W_fc[H,3H]`, `W_qkv[qkv_dim,2H]`
;;     (with `input_layernorm` & `hidden_norm` algebraically folded), `W_o`, `W_norm_ffn`, `MLP`, `W_norm_out`.
(def (eagle-keg3-payload-bytes (H : :fixnum) (I-d : :fixnum) (qtype : :fixnum)
                               (n-q : :fixnum := 8) (n-kv : :fixnum := 2) (hd : :fixnum := 128)
                               (flags : :fixnum := 0)) => :fixnum
  (let* ((q-dim    (fx* n-q hd))
         (kv-dim   (fx* n-kv hd))
         (qkv-dim  (fx+ q-dim (fx* 2 kv-dim)))
         (dir-2h?  (not (fx= (fxand flags +eagle-flag-direct-2h-qkv+) 0)))
         (lowrank? (not (fx= (fxand flags +eagle-flag-lowrank-bottleneck+) 0))))
    (if (or (fx<= H 0) (fx<= I-d 0) (fx<= n-q 0) (fx<= n-kv 0) (fx<= hd 0)
            (fx> hd 128) (not (fx= (fxmodulo n-q n-kv) 0))
            (not (fx= (fxmodulo H 32) 0)) (not (fx= (fxmodulo I-d 32) 0))
            (not (fx= (fxmodulo q-dim 32) 0)) (not (fx= (fxmodulo kv-dim 32) 0))
            (and (not (fx= qtype +eagle-dt-q4-0+)) (not (fx= qtype +eagle-dt-q8-0+))))
      0
      (if lowrank?
        ;; Low-Rank Residual Bottleneck layout (`R = q-dim`):
        ;; `g_fc[4H]` + `W_in[R,2H]` + `wn_z0[R]` + `W_qkv[qkv,R]` + `W_o[R,R]` +
        ;; `wn_ffn[R]` + `W_gate/up[I_d,R]` + `W_down[R,I_d]` + `wn_up[R]` +
        ;; `W_out[H,R]` + `wn_out[H]`.
        (+ (* 4 H     4)
           (* q-dim   (eagle-qrow-bytes (* 2 H) qtype))
           (* q-dim   4)
           (* qkv-dim (eagle-qrow-bytes q-dim qtype))
           (* q-dim   (eagle-qrow-bytes q-dim qtype))
           (* q-dim   4)
           (* I-d     (eagle-qrow-bytes q-dim qtype))
           (* I-d     (eagle-qrow-bytes q-dim qtype))
           (* q-dim   (eagle-qrow-bytes I-d qtype))
           (* q-dim   4)
           (* H       (eagle-qrow-bytes q-dim qtype))
           (* H       4))
        (+ (* H       (eagle-qrow-bytes (* 3 H) qtype))
           (if dir-2h?
             (* qkv-dim (eagle-qrow-bytes (* 2 H) qtype))
             (+ (* H       (eagle-qrow-bytes (* 2 H) qtype))
                (* H       4)
                (* qkv-dim (eagle-qrow-bytes H qtype))))
           (* H       (eagle-qrow-bytes q-dim qtype))
           (* H       4)
           (* I-d     (eagle-qrow-bytes H qtype))
           (* I-d     (eagle-qrow-bytes H qtype))
           (* H       (eagle-qrow-bytes I-d qtype))
           (* H       4))))))

;; Exact Draft KV Cache byte size (`K + V` FP32 across `max_seq + 16` slots).
(def (eagle-draft-kv-bytes (n-kv : :fixnum) (hd : :fixnum)
                           (max-seq : :fixnum := +eagle-draft-kv-max-seq+)) => :fixnum
  (if (or (fx<= n-kv 0) (fx<= hd 0) (fx<= max-seq 0))
    0
    (* 2 (+ max-seq +eagle-draft-kv-tree-slots+) n-kv hd 4)))

(def (eagle-keg3-file-bytes (H : :fixnum) (I-d : :fixnum) (qtype : :fixnum)
                            (n-q : :fixnum := 8) (n-kv : :fixnum := 2) (hd : :fixnum := 128)
                            (frspec-cnt : :fixnum := 0) (flags : :fixnum := 0)) => :fixnum
  (let ((wb (eagle-keg3-payload-bytes H I-d qtype n-q n-kv hd flags)))
    (if (or (fx<= wb 0) (fx< frspec-cnt 0) (fx> frspec-cnt +eagle-frspec-freq-cap+))
      0
      (+ +eagle-keg3-header-bytes+ wb (* frspec-cnt 4)))))

(def (eagle-keg3-extract-frspec-u32 (u8 : :u8vector) (off : :fixnum) (cnt : :fixnum)) => :u32vector
  (let ((out (make-u32vector cnt 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i cnt) out)
      (u32vector-set! out i (eagle-read-u32-le u8 (fx+ off (fx* i 4)))))))

(defstruct eagle-keg3-header
  ((H            : :fixnum)
   (I-d          : :fixnum)
   (qtype        : :fixnum)
   (eps-u32      : :fixnum)
   (n-q          : :fixnum)
   (n-kv         : :fixnum)
   (hd           : :fixnum)
   (rope-u32     : :fixnum)
   (frspec-cnt   : :fixnum)
   (flags        : :fixnum)
   (weight-bytes : :fixnum)
   (kv-bytes     : :fixnum)
   (total-bytes  : :fixnum))
  transparent: #t
  final: #t)

(def (eagle-keg3-parse-header (u8 : :u8vector) (H-exp : :fixnum))
  (let ((len (u8vector-length u8)))
    (if (fx< len +eagle-keg3-header-bytes+)
      #f
      (let* ((magic (eagle-read-u32-le u8 0))
             (fmt   (eagle-read-u32-le u8 4))
             (H     (eagle-read-u32-le u8 8))
             (I-d   (eagle-read-u32-le u8 12))
             (qtype (eagle-read-u32-le u8 16))
             (n-q   (eagle-read-u32-le u8 20))
             (n-kv  (eagle-read-u32-le u8 24))
             (hd    (eagle-read-u32-le u8 28))
             (rt    (let ((x (eagle-read-u32-le u8 32))) (if (fx= x 0) #x49742400 x)))
             (fcnt  (eagle-read-u32-le u8 36))
             (eps   (let ((x (eagle-read-u32-le u8 40))) (if (fx= x 0) #x358637BD x)))
             (flags (eagle-read-u32-le u8 44))
             (wsz   (eagle-keg3-payload-bytes H I-d qtype n-q n-kv hd flags))
             (kvsz  (eagle-draft-kv-bytes n-kv hd))
             (tot   (eagle-keg3-file-bytes H I-d qtype n-q n-kv hd fcnt flags)))
        (and (fx= magic +eagle-keg3-magic+) (fx= fmt 1) (fx= H H-exp)
             (fx> wsz 0) (fx> tot 0) (fx= len tot)
             (make-eagle-keg3-header H I-d qtype eps n-q n-kv hd rt fcnt flags wsz kvsz tot))))))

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

;; Model-blind discovery of the final `output_norm` op feeding `lm-in-bid`.
;; Returns `(values norm-wid norm-dtype eps-u32)` (`norm-wid = -1` if absent).
(def (discover-eagle-output-norm prog (taps : eagle-hidden-taps))
  (let* ((nops   (gpu-prog-op-count prog))
         (lm-in  (eagle-hidden-taps-lm-in-bid taps))
         (v      (make-u32vector 40 0))
         (wid    -1)
         (dt     0)
         (eps    #x358637BD))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops) (values wid dt eps))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)))
        (when (and (fx= k +mg-op-rmsnorm+) (fx= (u32vector-ref v 2) lm-in))
          (let ((w0 (u32vector-ref v 9)) (f0 (u32vector-ref v 33)))
            (when (and (fx>= w0 0) (fx< w0 #x80000000))
              (set! wid w0)
              (set! dt  (u32vector-ref v 17))
              (when (not (fx= f0 0)) (set! eps f0)))))))))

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

;; ---------------------------------------------------------------------------
;; 4. Composable POO Rollout Topology Algebra (`ADR-0246`, Zero Hardcoded Plans)
;;    Compiles declarative expansion edges `((parent-step . parent-rank) ...)`
;;    into hardware-verified GPU step records `#(pick-idx par-slot dst-slot
;;    anc-packed n-anc parent-step parent-rank depth)`.
;; ---------------------------------------------------------------------------

(def (%pack-anc-u32 (ancs : :list)) => :fixnum
  (let lp ((xs ancs) (j 0) (mask #xFFFFFFFF))
    (if (or (null? xs) (fx>= j 4))
      mask
      (let* ((sh   (fx* j 8))
             (clr  (bitwise-and mask (bitwise-not (arithmetic-shift #xFF sh))))
             (slot (bitwise-and (:- (car xs) :fixnum) #xFF)))
        (lp (cdr xs) (fx+ j 1) (bitwise-ior clr (arithmetic-shift slot sh)))))))

(def (compile-eagle-rollout-plan (edges : :list)) => :vector
  (let* ((m     (fxmin (fx- +eagle-max-rollout-steps+ 1) (length edges)))
         (slots (make-vector (fx+ m 1) 1))
         (ancs  (make-vector (fx+ m 1) '()))
         (deps  (make-vector (fx+ m 1) 1))
         (used? (make-vector (fx+ m 1) #f))
         (out   '()))
    (let lp ((xs edges) (si 1))
      (when (and (pair? xs) (fx<= si m))
        (let* ((e     (car xs))
               (pstep (:- (car e) :fixnum))
               (prank (:- (cdr e) :fixnum))
               (dst   (fx+ si 1)))
          (when (and (fx>= pstep 0) (fx< pstep si)
                     (fx>= prank 0) (fx< prank 4)
                     (fx< dst +eagle-draft-kv-tree-slots+)
                     (fx< dst +eagle-state-pool-slots+))
            (let* ((pslot  (vector-ref slots pstep))
                   (my-anc (if (fx= pstep 0) '() (append (vector-ref ancs pstep) (list pslot))))
                   (n-anc  (length my-anc))
                   (dep    (fx+ (vector-ref deps pstep) 1)))
              (when (fx<= n-anc 4)
                (vector-set! slots si dst)
                (vector-set! ancs  si my-anc)
                (vector-set! deps  si dep)
                (vector-set! used? pstep #t)
                (set! out (cons (vector (fx+ (fx* pstep 4) prank) pslot dst
                                        (%pack-anc-u32 my-anc) n-anc pstep prank dep #t)
                                out)))))
          (lp (cdr xs) (fx+ si 1)))))
    (let ((vec (list->vector (reverse out))))
      ;; Mark internal steps (`used?[si]`) vs leaf steps (`#f` -> skip redundant `norm_store`).
      (do ((j 0 (fx+ j 1))) ((fx>= j (vector-length vec)) vec)
        (let ((v (vector-ref vec j)))
          (vector-set! v 8 (vector-ref used? (fx+ j 1))))))))

(.def (EagleRolloutTopologyBase. self)
  topology-id:   'base
  edges:         '()
  compiled-plan: (compile-eagle-rollout-plan (.@ self edges))
  step-count:    (fx+ 1 (vector-length (.@ self compiled-plan))))

;; High-entropy Tier-2 compact probe: root + depth-2 spine (3 total steps, `< 0.9 ms`).
(.def (EagleNarrowProbeTopology. self [EagleRolloutTopologyBase.])
  topology-id: 'narrow-probe
  edges:       '((0 . 0) (1 . 0)))

;; Medium-entropy cold-prose bushy tree: root top-2 forks + depth-4 spine (5 total steps, `< 1.4 ms`).
(.def (EagleBushyProseTopology. self [EagleRolloutTopologyBase.])
  topology-id: 'bushy-prose
  edges:       '((0 . 0) (0 . 1) (1 . 0) (3 . 0)))

;; Medium-low entropy balanced spine + sibling fork (5 total steps, `< 1.2 ms`).
(.def (EagleBalancedBranchTopology. self [EagleRolloutTopologyBase.])
  topology-id: 'balanced-branch
  edges:       '((0 . 0) (0 . 1) (1 . 0) (3 . 0)))

;; Very-low entropy (`H < 1.1 bits`) deep spine up to hardware 4-ancestor bound (6 total steps).
(.def (EagleDeepSpineTopology. self [EagleRolloutTopologyBase.])
  topology-id: 'deep-spine
  edges:       '((0 . 0) (1 . 0) (2 . 0) (3 . 0) (4 . 0)))

;; Composable POO single-CB entropy-to-topology selector (override any slot via `.mix` / `.cc`).
;; Maps live Shannon predictive entropy `H_t` (bits) directly onto a single-CB rollout DAG
;; (`zero` extra Host-GPU barriers; obeys Maxwell's Demon Observer Cost Guard).
(.def (EagleEntropyTopologyPolicy. self)
  min-root-topk-mass:      0.24
  high-entropy-bits:       3.5
  medium-entropy-bits:     2.0
  low-entropy-bits:        1.1
  narrow-topology:         EagleNarrowProbeTopology.
  bushy-topology:          EagleBushyProseTopology.
  balanced-topology:       EagleBalancedBranchTopology.
  deep-topology:           EagleDeepSpineTopology.
  .admit-root-mass?:
    (lambda ((sum4 : :flonum))
      (fl>= sum4 (.@ self min-root-topk-mass)))
  .select-topology:
    (lambda ((h-bits : :flonum) (cap : :fixnum))
      (cond
        ((or (fx< cap 4) (fl> h-bits (.@ self high-entropy-bits)))
         (.@ self narrow-topology))
        ((fl< h-bits (.@ self low-entropy-bits))
         (.@ self deep-topology))
        ((fl> h-bits (.@ self medium-entropy-bits))
         (.@ self bushy-topology))
        (else
         (.@ self balanced-topology))))
  .select-plan:
    (lambda ((h-bits : :flonum) (cap : :fixnum))
      (.@ (.call self .select-topology h-bits cap) compiled-plan)))
