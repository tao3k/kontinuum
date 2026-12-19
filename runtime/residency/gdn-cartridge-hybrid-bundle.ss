;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dual-Regime Exact Low-Rank Chunked-WY Factorization & Multi-Layer 3:1 Hybrid
;;; Stack Cartridge Bundles (`runtime/residency/gdn-cartridge-hybrid-bundle.ss`,
;;; ADR-0120 / REQ-CART-2 & REQ-CART-6).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   1. Exact division-free Low-Rank Chunked-WY (`REQ-CART-2`):
;;;        `S_out = g_final * S_0 + U * (W_A * S_0 + W_B)`
;;;      where `(I_L + M) W_A = -beta * cum_a * K`, `(I_L + M) W_B = beta * V`,
;;;      `U_T[s, i] = w_decay[s] * K[s, i]` (`U = U_T^T`). Zero divisions even at
;;;      `alpha = 0.0` hard reset! Strictly smaller than dense `(A_D, B_D)` whenever
;;;      `1 + L * (2 * dk + dv) < dk * (dk + dv)` (`L <= 85` at Qwen4 `128x128`,
;;;      `5.33x` smaller & `4.0x` fewer mount FLOPs at `L = 16`).
;;;   2. Multi-Layer `3:1` Hybrid Stack Cartridge Bundles (`REQ-CART-6`):
;;;      Packages all `N_gdn` sealed per-layer algebraic cartridges with `N_gqa`
;;;      decoupled AST Spine anchor digests and an honest, formally proved discrete
;;;      Lipschitz inter-layer coupling drift envelope (`'exact-single-layer`,
;;;      `'weak-coupling-direct`, `'reanchor-required`).

(import :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-string)
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge)

(export gdn-wy-floats-per-head
        gdn-dense-floats-per-head
        select-gdn-cartridge-repr
        gdn-wy-apply-flops-faster?
        gdn-lowrank-wy-rec
        gdn-lowrank-wy-rec-wa-f32
        gdn-lowrank-wy?
        gdn-lowrank-wy-bytes
        gdn-lowrank-wy-seal
        compile-gdn-lowrank-wy-cartridge
        verify-gdn-lowrank-wy-integrity
        apply-gdn-lowrank-wy-to-state!
        expand-gdn-lowrank-wy->dense
        compute-cross-layer-coupling-drift
        evaluate-cross-layer-coupling-policy
        gdn-hybrid-bundle-rec
        gdn-hybrid-bundle?
        gdn-hybrid-bundle-seal
        gdn-hybrid-bundle-lineage
        gdn-hybrid-bundle-layer-carts
        gdn-hybrid-bundle-spine-digests
        make-hybrid-stack-cartridge-bundle
        verify-hybrid-stack-bundle
        compose-hybrid-stack-bundles)

(def +max-bps+ 10000)

;;; ============================================================================
;;; 1. Dual-Regime Crossover Rules (`REQ-CART-2`, Lean 4 Section 2 parity)
;;; ============================================================================

(def (gdn-wy-floats-per-head (seq-len : :fixnum) (dk : :fixnum) (dv : :fixnum)) => :integer
  (+ 1 (* seq-len (+ (* 2 dk) dv))))

(def (gdn-dense-floats-per-head (dk : :fixnum) (dv : :fixnum)) => :integer
  (* dk (+ dk dv)))

(def (select-gdn-cartridge-repr (seq-len : :fixnum) (dk : :fixnum) (dv : :fixnum)) => :symbol
  (if (and (> seq-len 0)
           (< (gdn-wy-floats-per-head seq-len dk dv)
              (gdn-dense-floats-per-head dk dv)))
    'lowrank-wy
    'dense-affine))

(def (gdn-wy-apply-flops-faster? (seq-len : :fixnum) (dk : :fixnum) (dv : :fixnum)) => :boolean
  (and (> dk 0) (> dv 0) (< (* 2 seq-len) dk)))

;;; ============================================================================
;;; 2. Exact Division-Free Low-Rank Chunked-WY Factorization (`REQ-CART-2`)
;;; ============================================================================

(defstruct gdn-lowrank-wy-rec
  (id domain-tag policy-seal n-heads rank dk dv has-hard-reset?
   g-final-f32 ut-f32 wa-f32 wb-f32 lineage-ids wy-seal)
  final: #t)

(def (gdn-lowrank-wy? x) => :boolean
  (gdn-lowrank-wy-rec? x))

(def (gdn-lowrank-wy-seal w) (gdn-lowrank-wy-rec-wy-seal w))

(def (gdn-lowrank-wy-bytes (nh : :fixnum) (rank : :fixnum) (dk : :fixnum) (dv : :fixnum)) => :integer
  (* nh (gdn-wy-floats-per-head rank dk dv) 4))

(def (%compute-wy-seal cid dtag pseal nh r dk dv reset? gf ut wa wb lin) => :string
  (let* ((h0 (fnv64-string
               (string-append "wy-v1|"
                              (gdn-cartridge-meta-string cid dtag pseal nh dk dv r reset? lin))))
         (h1 (gdn-fnv64-f32vector h0 gf))
         (h2 (gdn-fnv64-f32vector h1 ut))
         (h3 (gdn-fnv64-f32vector h2 wa))
         (h4 (gdn-fnv64-f32vector h3 wb)))
    (gdn-hex64 h4)))

(def (%dot-slice (a : :f32vector) (ao : :fixnum) (b : :f32vector) (bo : :fixnum) (n : :fixnum))
  (let lp ((i 0) (acc 0.0))
    (if (fx>= i n) acc
      (lp (fx+ i 1) (fl+ acc (fl* (f32vector-ref a (fx+ ao i))
                                  (f32vector-ref b (fx+ bo i))))))))

;; Compile head-major document trace `(k-all, v-all, alpha-all, beta-all)` of length `L >= 1`
;; into exact unit-lower-triangular Low-Rank Chunked-WY form (zero divisions!).
;; Returns `(values ok? code wy-cartridge-or-error stats-hash)`.
(def (compile-gdn-lowrank-wy-cartridge
       (cid : :string)
       (nh : :fixnum) (seq-len : :fixnum) (dk : :fixnum) (dv : :fixnum)
       (k-all : :f32vector) (v-all : :f32vector)
       (alpha-all : :f32vector) (beta-all : :f32vector)
       domain-tag policy-seal)
  (cond
   ((or (not (string? cid)) (fx= (string-length cid) 0)
        (not (integer? domain-tag)) (<= domain-tag 0)
        (not (string? policy-seal)) (fx= (string-length policy-seal) 0)
        (fx< nh 1) (fx< seq-len 1)
        (fx< dk 16) (fx> dk 256) (not (fx= (fxand dk 15) 0))
        (fx< dv 16) (fx> dv 256) (not (fx= (fxand dv 15) 0)))
    (values #f 400 (hash ("error" "invalid-wy-compile-params")) #f))
   ((or (fx< (f32vector-length k-all) (fx* nh (fx* seq-len dk)))
        (fx< (f32vector-length v-all) (fx* nh (fx* seq-len dv)))
        (fx< (f32vector-length alpha-all) (fx* nh seq-len))
        (fx< (f32vector-length beta-all) (fx* nh seq-len)))
    (values #f 400 (hash ("error" "wy-input-buffer-too-small")) #f))
   (else
    (let* ((L      seq-len)
           (gf     (make-f32vector nh 0.0))
           (ut     (make-f32vector (fx* nh (fx* L dk)) 0.0))
           (wa     (make-f32vector (fx* nh (fx* L dk)) 0.0))
           (wb     (make-f32vector (fx* nh (fx* L dv)) 0.0))
           (reset? #f)
           (cum-a  (make-f32vector L 0.0))
           (wdec   (make-f32vector L 0.0))
           (gmat   (make-f32vector (fx* L L) 0.0)))
      (let hlp ((h 0))
        (when (fx< h nh)
          (let ((kbase (fx* h (fx* L dk)))
                (vbase (fx* h (fx* L dv)))
                (sbase (fx* h L)))
            ;; Forward cumulative decay `cum_a[t] = prod_{r=0..t} alpha[r]` (zero divisions).
            (let tlp ((t 0) (acc 1.0))
              (when (fx< t L)
                (let* ((at (f32vector-ref alpha-all (fx+ sbase t)))
                       (na (fl* acc at)))
                  (when (fl= at 0.0) (set! reset? #t))
                  (f32vector-set! cum-a t na)
                  (tlp (fx+ t 1) na))))
            ;; Backward relative decay `wdec[L-1] = 1`, `wdec[s-1] = wdec[s] * alpha[s]`.
            (f32vector-set! wdec (fx- L 1) 1.0)
            (let blp ((s (fx- L 1)))
              (when (fx> s 0)
                (f32vector-set! wdec (fx- s 1)
                                (fl* (f32vector-ref wdec s)
                                     (f32vector-ref alpha-all (fx+ sbase s))))
                (blp (fx- s 1))))
            (f32vector-set! gf h (fl* (f32vector-ref wdec 0)
                                      (f32vector-ref alpha-all sbase)))
            ;; Strictly lower-triangular `G[t, s] = prod_{r=s+1..t} alpha[r]`.
            (let tlp ((t 1))
              (when (fx< t L)
                (f32vector-set! gmat (fx+ (fx* t L) (fx- t 1))
                                (f32vector-ref alpha-all (fx+ sbase t)))
                (let slp ((s (fx- t 2)))
                  (when (fx>= s 0)
                    (f32vector-set! gmat (fx+ (fx* t L) s)
                                    (fl* (f32vector-ref gmat (fx+ (fx* t L) (fx+ s 1)))
                                         (f32vector-ref alpha-all (fx+ sbase (fx+ s 1)))))
                    (slp (fx- s 1))))
                (tlp (fx+ t 1))))
            ;; U_T[s, i] = wdec[s] * K[s, i]
            (let slp ((s 0))
              (when (fx< s L)
                (let ((wd (f32vector-ref wdec s))
                      (ro (fx+ kbase (fx* s dk))))
                  (let ilp ((i 0))
                    (when (fx< i dk)
                      (f32vector-set! ut (fx+ ro i) (fl* wd (f32vector-ref k-all (fx+ ro i))))
                      (ilp (fx+ i 1)))))
                (slp (fx+ s 1))))
            ;; Forward substitution: `(I_L + M) W_A = -beta*cum_a*K`, `(I_L + M) W_B = beta*V`.
            (let tlp ((t 0))
              (when (fx< t L)
                (let* ((bt   (f32vector-ref beta-all (fx+ sbase t)))
                       (ct   (f32vector-ref cum-a t))
                       (negc (fl* (fl- 0.0 bt) ct))
                       (krow (fx+ kbase (fx* t dk)))
                       (vrow (fx+ vbase (fx* t dv))))
                  (let ilp ((i 0))
                    (when (fx< i dk)
                      (f32vector-set! wa (fx+ krow i) (fl* negc (f32vector-ref k-all (fx+ krow i))))
                      (ilp (fx+ i 1))))
                  (let jlp ((j 0))
                    (when (fx< j dv)
                      (f32vector-set! wb (fx+ vrow j) (fl* bt (f32vector-ref v-all (fx+ vrow j))))
                      (jlp (fx+ j 1))))
                  (let slp ((s 0))
                    (when (fx< s t)
                      (let* ((ksrow (fx+ kbase (fx* s dk)))
                             (vsrow (fx+ vbase (fx* s dv)))
                             (mts   (fl* bt (fl* (f32vector-ref gmat (fx+ (fx* t L) s))
                                                 (%dot-slice k-all krow k-all ksrow dk)))))
                        (unless (fl= mts 0.0)
                          (let ilp ((i 0))
                            (when (fx< i dk)
                              (let ((idx (fx+ krow i)))
                                (f32vector-set! wa idx (fl- (f32vector-ref wa idx)
                                                            (fl* mts (f32vector-ref wa (fx+ ksrow i))))))
                              (ilp (fx+ i 1))))
                          (let jlp ((j 0))
                            (when (fx< j dv)
                              (let ((idx (fx+ vrow j)))
                                (f32vector-set! wb idx (fl- (f32vector-ref wb idx)
                                                            (fl* mts (f32vector-ref wb (fx+ vsrow j))))))
                              (jlp (fx+ j 1))))))
                      (slp (fx+ s 1)))))
                (tlp (fx+ t 1)))))
          (hlp (fx+ h 1))))
      (let* ((lin  (list cid))
             (seal (%compute-wy-seal cid domain-tag policy-seal nh L dk dv reset? gf ut wa wb lin))
             (rec  (make-gdn-lowrank-wy-rec
                     cid domain-tag policy-seal nh L dk dv reset? gf ut wa wb lin seal))
             (wyb  (gdn-lowrank-wy-bytes nh L dk dv))
             (dnb  (gdn-cartridge-f32-bytes nh dk dv)))
        (values #t 200 rec
                (hash ("repr"            'lowrank-wy)
                      ("recommended"     (select-gdn-cartridge-repr L dk dv))
                      ("rank"            L)
                      ("has_hard_reset"  reset?)
                      ("wy_bytes"        wyb)
                      ("dense_bytes"     dnb)
                      ("smaller_than_dense" (< wyb dnb))
                      ("flops_faster"    (gdn-wy-apply-flops-faster? L dk dv))
                      ("wy_seal"         seal))))))))

(def (verify-gdn-lowrank-wy-integrity wy expected-domain expected-policy-seal)
  (cond
   ((not (gdn-lowrank-wy-rec? wy))
    (values #f 400 (hash ("error" "not-a-lowrank-wy-cartridge"))))
   ((not (and (integer? expected-domain) (> expected-domain 0)
              (string? expected-policy-seal) (> (string-length expected-policy-seal) 0)))
    (values #f 400 (hash ("error" "invalid-expected-policy-binding"))))
   (else
    (let* ((cid  (gdn-lowrank-wy-rec-id wy))
           (d    (gdn-lowrank-wy-rec-domain-tag wy))
           (s    (gdn-lowrank-wy-rec-policy-seal wy))
           (nh   (gdn-lowrank-wy-rec-n-heads wy))
           (r    (gdn-lowrank-wy-rec-rank wy))
           (dk   (gdn-lowrank-wy-rec-dk wy))
           (dv   (gdn-lowrank-wy-rec-dv wy))
           (rst? (gdn-lowrank-wy-rec-has-hard-reset? wy))
           (gf   (gdn-lowrank-wy-rec-g-final-f32 wy))
           (ut   (gdn-lowrank-wy-rec-ut-f32 wy))
           (wa   (gdn-lowrank-wy-rec-wa-f32 wy))
           (wb   (gdn-lowrank-wy-rec-wb-f32 wy))
           (lin  (gdn-lowrank-wy-rec-lineage-ids wy))
           (st   (gdn-lowrank-wy-rec-wy-seal wy)))
      (cond
       ((not (string=? st (%compute-wy-seal cid d s nh r dk dv rst? gf ut wa wb lin)))
        (values #f 422 (hash ("error" "wy-cartridge-seal-tampered") ("cartridge_id" cid))))
       ((or (not (= d expected-domain)) (not (string=? s expected-policy-seal)))
        (values #f 403 (hash ("error" "wy-cartridge-policy-or-tenant-mismatch")
                             ("u32_domain_collided"
                              (and (not (= d expected-domain))
                                   (= (gdn-u32-low d) (gdn-u32-low expected-domain)))))))
       (else
        (values #t 200 (hash ("cartridge_id" cid) ("rank" r) ("wy_seal" st)))))))))

;; Factorized `O(L * dk * dv)` mount: `S_out = g_final * S_0 + U * (W_A * S_0 + W_B)`.
(def (apply-gdn-lowrank-wy-to-state! wy (s-f32 : :f32vector)
                                     expected-domain expected-policy-seal
                                     commit?: (commit? #t)
                                     slab-pool: (slab-pool #f))
  (let-values (((ok? code rep) (verify-gdn-lowrank-wy-integrity wy expected-domain expected-policy-seal)))
    (if (not ok?)
      (begin (hash-put! rep "state_mutated" #f) (values #f code rep))
      (let* ((nh   (gdn-lowrank-wy-rec-n-heads wy))
             (r    (gdn-lowrank-wy-rec-rank wy))
             (dk   (gdn-lowrank-wy-rec-dk wy))
             (dv   (gdn-lowrank-wy-rec-dv wy))
             (ss   (fx* dk dv))
             (need (fx* nh ss)))
        (if (fx< (f32vector-length s-f32) need)
          (values #f 400 (hash ("error" "state-buffer-too-small") ("state_mutated" #f)))
          (if (not commit?)
            (values #t 200 (hash ("status" 'readonly-aborted) ("repr" 'lowrank-wy)
                                 ("state_mutated" #f) ("wy_seal" (gdn-lowrank-wy-seal wy))))
            (let* ((gf  (gdn-lowrank-wy-rec-g-final-f32 wy))
                   (ut  (gdn-lowrank-wy-rec-ut-f32 wy))
                   (wa  (gdn-lowrank-wy-rec-wa-f32 wy))
                   (wb  (gdn-lowrank-wy-rec-wb-f32 wy))
                   (run-h
                     (lambda (h)
                       (let* ((g     (f32vector-ref gf h))
                              (kbase (fx* h (fx* r dk)))
                              (vbase (fx* h (fx* r dv)))
                              (sbase (fx* h ss))
                              ;; delta[t, j] = WB[t, j] + sum_i WA[t, i] * S_0[i, j]
                              (del   (make-f32vector (fx* r dv) 0.0)))
                         (let tlp ((t 0))
                           (when (fx< t r)
                             (let ((wr (fx+ kbase (fx* t dk)))
                                   (br (fx+ vbase (fx* t dv)))
                                   (dr (fx* t dv)))
                               (let jlp ((j 0))
                                 (when (fx< j dv)
                                   (f32vector-set! del (fx+ dr j) (f32vector-ref wb (fx+ br j)))
                                   (jlp (fx+ j 1))))
                               (let ilp ((i 0))
                                 (when (fx< i dk)
                                   (let ((wv (f32vector-ref wa (fx+ wr i))))
                                     (unless (fl= wv 0.0)
                                       (let ((sr (fx+ sbase (fx* i dv))))
                                         (let jlp ((j 0))
                                           (when (fx< j dv)
                                             (let ((di (fx+ dr j)))
                                               (f32vector-set! del di
                                                               (fl+ (f32vector-ref del di)
                                                                    (fl* wv (f32vector-ref s-f32 (fx+ sr j))))))
                                             (jlp (fx+ j 1)))))))
                                   (ilp (fx+ i 1)))))
                             (tlp (fx+ t 1))))
                         ;; S_out[i, j] = g * S_0[i, j] + sum_t U_T[t, i] * delta[t, j]
                         (let ilp ((i 0))
                           (when (fx< i dk)
                             (let ((sr (fx+ sbase (fx* i dv))))
                               (let jlp ((j 0))
                                 (when (fx< j dv)
                                   (f32vector-set! s-f32 (fx+ sr j) (fl* g (f32vector-ref s-f32 (fx+ sr j))))
                                   (jlp (fx+ j 1))))
                               (let tlp ((t 0))
                                 (when (fx< t r)
                                   (let ((uv (f32vector-ref ut (fx+ kbase (fx+ (fx* t dk) i)))))
                                     (unless (fl= uv 0.0)
                                       (let ((dr (fx* t dv)))
                                         (let jlp ((j 0))
                                           (when (fx< j dv)
                                             (let ((si (fx+ sr j)))
                                               (f32vector-set! s-f32 si
                                                               (fl+ (f32vector-ref s-f32 si)
                                                                    (fl* uv (f32vector-ref del (fx+ dr j))))))
                                             (jlp (fx+ j 1)))))))
                                   (tlp (fx+ t 1)))))
                             (ilp (fx+ i 1))))))))
              (if (and slab-pool (fx>= nh 2))
                (dynamic-wave-execute-fanout! nh slab-pool (lambda (_w _s h) (run-h h)) nh 1)
                (let hlp ((h 0)) (when (fx< h nh) (run-h h) (hlp (fx+ h 1)))))
              (values #t 200 (hash ("status" 'mounted) ("repr" 'lowrank-wy)
                                   ("rank" r) ("state_mutated" #t)
                                   ("wy_seal" (gdn-lowrank-wy-seal wy)))))))))))

;; Exact dense expansion `A_D = g_final * I_{dk} + U * W_A`, `B_D = U * W_B`.
(def (expand-gdn-lowrank-wy->dense wy expected-domain expected-policy-seal)
  (let-values (((ok? code rep) (verify-gdn-lowrank-wy-integrity wy expected-domain expected-policy-seal)))
    (if (not ok?)
      (values #f code rep)
      (let* ((cid  (gdn-lowrank-wy-rec-id wy))
             (nh   (gdn-lowrank-wy-rec-n-heads wy))
             (r    (gdn-lowrank-wy-rec-rank wy))
             (dk   (gdn-lowrank-wy-rec-dk wy))
             (dv   (gdn-lowrank-wy-rec-dv wy))
             (rst? (gdn-lowrank-wy-rec-has-hard-reset? wy))
             (gf   (gdn-lowrank-wy-rec-g-final-f32 wy))
             (ut   (gdn-lowrank-wy-rec-ut-f32 wy))
             (wa   (gdn-lowrank-wy-rec-wa-f32 wy))
             (wb   (gdn-lowrank-wy-rec-wb-f32 wy))
             (lin  (gdn-lowrank-wy-rec-lineage-ids wy))
             (af   (make-f32vector (fx* nh (fx* dk dk)) 0.0))
             (bf   (make-f32vector (fx* nh (fx* dk dv)) 0.0)))
        (let hlp ((h 0))
          (when (fx< h nh)
            (let ((g     (f32vector-ref gf h))
                  (abase (fx* h (fx* dk dk)))
                  (bbase (fx* h (fx* dk dv)))
                  (kbase (fx* h (fx* r dk)))
                  (vbase (fx* h (fx* r dv))))
              (let ilp ((i 0))
                (when (fx< i dk)
                  (f32vector-set! af (fx+ abase (fx+ (fx* i dk) i)) g)
                  (let tlp ((t 0))
                    (when (fx< t r)
                      (let ((uv (f32vector-ref ut (fx+ kbase (fx+ (fx* t dk) i)))))
                        (unless (fl= uv 0.0)
                          (let ((war (fx+ kbase (fx* t dk)))
                                (wbr (fx+ vbase (fx* t dv)))
                                (ar  (fx+ abase (fx* i dk)))
                                (br  (fx+ bbase (fx* i dv))))
                            (let jlp ((j 0))
                              (when (fx< j dk)
                                (let ((ai (fx+ ar j)))
                                  (f32vector-set! af ai (fl+ (f32vector-ref af ai)
                                                             (fl* uv (f32vector-ref wa (fx+ war j))))))
                                (jlp (fx+ j 1))))
                            (let jlp ((j 0))
                              (when (fx< j dv)
                                (let ((bi (fx+ br j)))
                                  (f32vector-set! bf bi (fl+ (f32vector-ref bf bi)
                                                             (fl* uv (f32vector-ref wb (fx+ wbr j))))))
                                (jlp (fx+ j 1)))))))
                      (tlp (fx+ t 1))))
                  (ilp (fx+ i 1)))))
            (hlp (fx+ h 1))))
        (values #t 200
                (make-sealed-gdn-cartridge
                  cid expected-domain expected-policy-seal nh dk dv r rst? af bf lin))))))

;;; ============================================================================
;;; 3. Multi-Layer 3:1 Hybrid Stack Cartridge Bundles (`REQ-CART-6`)
;;; ============================================================================

;; Discrete Lipschitz inter-layer coupling drift in `[0, 10000]` bps
;; (matches `GdnCartridgeLowRankAndCouplingSafety.lean` `computeCouplingDrift`).
(def (compute-cross-layer-coupling-drift (n-layers : :fixnum)
                                         (base-bps : :fixnum)
                                         (gain-bps : :fixnum)) => :fixnum
  (if (fx<= n-layers 1)
    0
    (let ((b (fxmax 0 base-bps))
          (g (fxmax 0 gain-bps)))
      (let lp ((k (fx- n-layers 1)) (cur 0))
        (if (fx<= k 0)
          cur
          (let* ((nxt (+ cur b (quotient (* cur g) +max-bps+)))
                 (cap (min +max-bps+ nxt)))
            (lp (fx- k 1) cap)))))))

(def (evaluate-cross-layer-coupling-policy (n-layers : :fixnum)
                                           (base-bps : :fixnum)
                                           (gain-bps : :fixnum)
                                           tau-drift-bps: (tau-bps 1500)
                                           seam-cap: (seam-cap 64))
  (cond
   ((or (fx< n-layers 1) (fx< base-bps 0) (fx< gain-bps 0)
        (fx< tau-bps 0) (fx> tau-bps +max-bps+) (fx< seam-cap 0))
    (values #f 400 (hash ("error" "invalid-coupling-policy-params"))))
   (else
    (let* ((drift (compute-cross-layer-coupling-drift n-layers base-bps gain-bps))
           (mode  (cond ((fx<= n-layers 1)   'exact-single-layer)
                        ((fx<= drift tau-bps) 'weak-coupling-direct)
                        (else                'reanchor-required)))
           (req?  (eq? mode 'reanchor-required))
           (rtoks (if (not req?)
                    0
                    (min seam-cap (max 1 (quotient (+ (- drift tau-bps) 249) 250))))))
      (values #t 200
              (hash ("mode"              mode)
                    ("n_layers"          n-layers)
                    ("drift_bps"         drift)
                    ("tau_drift_bps"     tau-bps)
                    ("exact_single_layer" (fx<= n-layers 1))
                    ("reanchor_required" req?)
                    ("reanchor_tokens"   rtoks)))))))

(defstruct gdn-hybrid-bundle-rec
  (id domain-tag policy-seal n-gdn-layers n-gqa-layers
   layer-carts spine-digests token-count lineage-ids bundle-seal)
  final: #t)

(def (gdn-hybrid-bundle? x) => :boolean (gdn-hybrid-bundle-rec? x))
(def (gdn-hybrid-bundle-seal b) (gdn-hybrid-bundle-rec-bundle-seal b))
(def (gdn-hybrid-bundle-lineage b) (gdn-hybrid-bundle-rec-lineage-ids b))
(def (gdn-hybrid-bundle-layer-carts b) (gdn-hybrid-bundle-rec-layer-carts b))
(def (gdn-hybrid-bundle-spine-digests b) (gdn-hybrid-bundle-rec-spine-digests b))

(def (%compute-bundle-seal bid dtag pseal ngdn ngqa carts spines tcnt lin) => :string
  (let ((cseals (map gdn-cartridge-content-seal (vector->list carts))))
    (gdn-hex64
      (fnv64-string
        (string-append
          "hyb-bundle-v1|" bid "|" (number->string dtag) "|" pseal "|"
          (number->string ngdn) "|" (number->string ngqa) "|" (number->string tcnt) "|"
          (gdn-join-strings lin ",") "|"
          (gdn-join-strings cseals ";") "|"
          (gdn-join-strings (vector->list spines) ";"))))))

;; Build sealed `3:1` hybrid stack bundle (`n-gdn-layers` cartridges + `n-gqa-layers` AST Spine digests).
;; Rejects partial/mismatched layer counts (`422`), tampered layers (`422`), and cross-tenant/`u32`
;; collision or policy drift (`403`).
(def (make-hybrid-stack-cartridge-bundle
       (bid : :string)
       (n-gdn-layers : :fixnum) (n-gqa-layers : :fixnum)
       (gdn-carts-list : :list) (gqa-spines-list : :list)
       domain-tag policy-seal
       lineage-ids: (lin-in #f))
  (cond
   ((or (fx= (string-length bid) 0) (fx< n-gdn-layers 1) (fx< n-gqa-layers 0)
        (not (integer? domain-tag)) (<= domain-tag 0)
        (not (string? policy-seal)) (fx= (string-length policy-seal) 0))
    (values #f 400 (hash ("error" "invalid-hybrid-bundle-params"))))
   ((not (fx= (length gdn-carts-list) n-gdn-layers))
    (values #f 422 (hash ("error"    "incomplete-gdn-layer-cartridges")
                         ("expected" n-gdn-layers)
                         ("actual"   (length gdn-carts-list)))))
   ((not (fx= (length gqa-spines-list) n-gqa-layers))
    (values #f 422 (hash ("error"    "incomplete-gqa-spine-digests")
                         ("expected" n-gqa-layers)
                         ("actual"   (length gqa-spines-list)))))
   ((let lp ((ss gqa-spines-list))
      (cond ((null? ss) #f)
            ((not (and (string? (car ss)) (> (string-length (car ss)) 0))) #t)
            (else (lp (cdr ss)))))
    (values #f 400 (hash ("error" "invalid-gqa-spine-digest"))))
   (else
    (let ((cv (list->vector gdn-carts-list))
          (sv (list->vector gqa-spines-list))
          (t0 (gdn-cartridge-token-count (car gdn-carts-list))))
      (let lp ((i 0))
        (if (fx>= i n-gdn-layers)
          (let* ((lin  (or lin-in (list bid)))
                 (seal (%compute-bundle-seal bid domain-tag policy-seal
                                             n-gdn-layers n-gqa-layers cv sv t0 lin)))
            (values #t 200
                    (make-gdn-hybrid-bundle-rec
                      bid domain-tag policy-seal n-gdn-layers n-gqa-layers cv sv t0 lin seal)))
          (let ((c (vector-ref cv i)))
            (let-values (((ok? code rep) (verify-gdn-cartridge-integrity c domain-tag policy-seal)))
              (cond
               ((not ok?)
                (hash-put! rep "layer_index" i)
                (values #f code rep))
               ((not (= (gdn-cartridge-token-count c) t0))
                (values #f 422 (hash ("error" "mismatched-layer-token-count") ("layer_index" i))))
               (else (lp (fx+ i 1))))))))))))

(def (verify-hybrid-stack-bundle bundle expected-domain expected-policy-seal)
  (if (not (gdn-hybrid-bundle-rec? bundle))
    (values #f 400 (hash ("error" "not-a-hybrid-bundle")))
    (let* ((bid  (gdn-hybrid-bundle-rec-id bundle))
           (d    (gdn-hybrid-bundle-rec-domain-tag bundle))
           (s    (gdn-hybrid-bundle-rec-policy-seal bundle))
           (ngdn (gdn-hybrid-bundle-rec-n-gdn-layers bundle))
           (ngqa (gdn-hybrid-bundle-rec-n-gqa-layers bundle))
           (cv   (gdn-hybrid-bundle-rec-layer-carts bundle))
           (sv   (gdn-hybrid-bundle-rec-spine-digests bundle))
           (tc   (gdn-hybrid-bundle-rec-token-count bundle))
           (lin  (gdn-hybrid-bundle-rec-lineage-ids bundle))
           (st   (gdn-hybrid-bundle-rec-bundle-seal bundle)))
      (cond
       ((or (not (fx= (vector-length cv) ngdn)) (not (fx= (vector-length sv) ngqa)))
        (values #f 422 (hash ("error" "corrupt-hybrid-bundle-layer-counts"))))
       ((not (string=? st (%compute-bundle-seal bid d s ngdn ngqa cv sv tc lin)))
        (values #f 422 (hash ("error" "hybrid-bundle-seal-tampered"))))
       ((or (not (= d expected-domain)) (not (string=? s expected-policy-seal)))
        (values #f 403 (hash ("error" "hybrid-bundle-policy-or-tenant-mismatch")
                             ("u32_domain_collided"
                              (and (not (= d expected-domain))
                                   (= (gdn-u32-low d) (gdn-u32-low expected-domain)))))))
       (else
        (let lp ((i 0))
          (if (fx>= i ngdn)
            (values #t 200 (hash ("bundle_id" bid) ("n_gdn_layers" ngdn)
                                 ("n_gqa_layers" ngqa) ("token_count" tc)
                                 ("bundle_seal" st)))
            (let-values (((ok? code rep)
                          (verify-gdn-cartridge-integrity (vector-ref cv i) d s)))
              (if ok? (lp (fx+ i 1))
                (begin (hash-put! rep "layer_index" i) (values #f code rep)))))))))))

;; Compose two `3:1` hybrid stack bundles layer-by-layer (`b1 |> b2`) and emit
;; the honest inter-layer Lipschitz coupling drift & re-anchor decision report!
(def (compose-hybrid-stack-bundles b1 b2
                                   new-id: (new-id #f)
                                   base-drift-bps: (base-bps 120)
                                   gain-bps: (gain-bps 200)
                                   tau-drift-bps: (tau-bps 1500)
                                   seam-cap: (seam-cap 64)
                                   slab-pool: (slab-pool #f))
  (if (or (not (gdn-hybrid-bundle-rec? b1)) (not (gdn-hybrid-bundle-rec? b2)))
    (values #f 400 (hash ("error" "not-a-hybrid-bundle")) #f)
    (let ((d (gdn-hybrid-bundle-rec-domain-tag b1))
          (s (gdn-hybrid-bundle-rec-policy-seal b1)))
      (let-values (((o1 c1 r1) (verify-hybrid-stack-bundle b1 d s)))
        (if (not o1)
          (values #f c1 r1 #f)
          (let-values (((o2 c2 r2) (verify-hybrid-stack-bundle b2 d s)))
            (if (not o2)
              (values #f c2 r2 #f)
              (let ((ngdn (gdn-hybrid-bundle-rec-n-gdn-layers b1))
                    (ngqa (gdn-hybrid-bundle-rec-n-gqa-layers b1)))
                (if (not (and (fx= ngdn (gdn-hybrid-bundle-rec-n-gdn-layers b2))
                              (fx= ngqa (gdn-hybrid-bundle-rec-n-gqa-layers b2))))
                  (values #f 422 (hash ("error" "hybrid-bundle-layer-mismatch")) #f)
                  (let ((cv1 (gdn-hybrid-bundle-rec-layer-carts b1))
                        (cv2 (gdn-hybrid-bundle-rec-layer-carts b2))
                        (sv1 (gdn-hybrid-bundle-rec-spine-digests b1))
                        (sv2 (gdn-hybrid-bundle-rec-spine-digests b2)))
                    (let lp ((i 0) (acc '()))
                      (if (fx>= i ngdn)
                        (let* ((spines (let slp ((j 0) (sa '()))
                                         (if (fx>= j ngqa) (reverse sa)
                                           (slp (fx+ j 1)
                                                (cons (gdn-hex64
                                                        (fnv64-string
                                                          (string-append (vector-ref sv1 j)
                                                                         "|>" (vector-ref sv2 j))))
                                                      sa)))))
                               (bid (or new-id (string-append "(" (gdn-hybrid-bundle-rec-id b1)
                                                              "|>" (gdn-hybrid-bundle-rec-id b2) ")")))
                               (lin (append (gdn-hybrid-bundle-lineage b1)
                                            (gdn-hybrid-bundle-lineage b2))))
                          (let-values (((bok bcode bres)
                                        (make-hybrid-stack-cartridge-bundle
                                          bid ngdn ngqa (reverse acc) spines d s lineage-ids: lin))
                                       ((pok pcode prep)
                                        (evaluate-cross-layer-coupling-policy
                                          (fx+ ngdn ngqa) base-bps gain-bps
                                          tau-drift-bps: tau-bps seam-cap: seam-cap)))
                            (cond ((not bok) (values #f bcode bres #f))
                                  ((not pok) (values #f pcode prep #f))
                                  (else (values #t 200 bres prep)))))
                        (let-values (((cok ccode cm)
                                      (compose-gdn-cartridges (vector-ref cv1 i) (vector-ref cv2 i)
                                                              slab-pool: slab-pool)))
                          (if (not cok)
                            (values #f ccode cm #f)
                            (lp (fx+ i 1) (cons cm acc))))))))))))))))
