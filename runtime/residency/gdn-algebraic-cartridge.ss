;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Position-Independent Algebraic GDN State Cartridges (Associative Affine Monoid)
;;; (`runtime/residency/gdn-algebraic-cartridge.ss`, ADR-0094 x ADR-0099).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;
;;; Breaks the strict prefix-order lock of RadixAttention / prefix KV caches by lifting
;;; Kontinuum's real ARM64 NEON Chunked-WY Gated DeltaNet recurrence (`ADR-0094`):
;;;   S_t = alpha_t * (I - beta_t * k_t * k_t^T) * S_{t-1} + beta_t * k_t * v_t^T
;;; into a position-independent, fixed-size `O(n_heads * (d_k^2 + d_k * d_v))`
;;; left-affine transition operator `M_D = (A_D, B_D)` for ANY document/module `D`
;;; of arbitrary length `L`:
;;;   - Application:  `apply((A_D, B_D), S_0) = A_D * S_0 + B_D`
;;;   - Identity:     `e = (I_{d_k}, 0_{d_k x d_v})`
;;;   - Composition:  `(A_1, B_1) |> (A_2, B_2) = (A_2 * A_1, A_2 * B_1 + B_2)`
;;;                   (strictly associative, non-commutative, division-free even at `alpha = 0`!)
;;;   - Zero-C NEON Extraction: compiles `B_D = Phi_D(0; K, V)` and `A_D = Phi_D(I; K, 0)`
;;;     directly via the existing ARM64 NEON C11 `execute-gdn-wy-fused-smp!` kernel!
;;;   - Security: exact 64-bit `(domain_tag, policy_seal)` isolation (immune to `u32`
;;;     modular aliasing) + IEEE-754 bit-level FNV-64 `content_seal` (`422` on 1-bit flip)
;;;     + `commit?: #f` `0-ULP` readonly mount guard + ~4x `Q8_0` row-symmetric codec.

(import :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-string)
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec)

(export gdn-algebraic-cartridge-rec
        make-gdn-algebraic-cartridge-rec
        gdn-algebraic-cartridge?
        gdn-cartridge-exact-identity?
        gdn-cartridge-id
        gdn-cartridge-domain-tag
        gdn-cartridge-policy-seal
        gdn-cartridge-n-heads
        gdn-cartridge-dk
        gdn-cartridge-dv
        gdn-cartridge-token-count
        gdn-cartridge-has-hard-reset?
        gdn-cartridge-a-f32
        gdn-cartridge-b-f32
        gdn-cartridge-lineage-ids
        gdn-cartridge-content-seal
        gdn-cartridge-f32-bytes
        gdn-cartridge-q8-rec
        gdn-cartridge-q8-rec-a-u8
        gdn-cartridge-q8?
        gdn-cartridge-q8-bytes
        gdn-cartridge-q8-seal
        compute-gdn-cartridge-seal
        make-sealed-gdn-cartridge
        make-gdn-identity-cartridge
        verify-gdn-cartridge-integrity
        compile-gdn-algebraic-cartridge-smp!
        compose-gdn-cartridges
        compose-gdn-cartridges-list
        compose-gdn-cartridges-tree-smp!
        apply-gdn-cartridge-to-state!
        quantize-gdn-cartridge-q8
        dequantize-gdn-cartridge-q8)

(def +fnv64-offset+ #xCBF29CE484222325)
(def +fnv64-prime+  #x100000001B3)
(def +fnv64-mask+   #xFFFFFFFFFFFFFFFF)

(defstruct gdn-algebraic-cartridge-rec
  (id domain-tag policy-seal n-heads dk dv token-count has-hard-reset?
   a-f32 b-f32 lineage-ids content-seal)
  final: #t)

(def (gdn-algebraic-cartridge? x) => :boolean
  (gdn-algebraic-cartridge-rec? x))

(def (gdn-cartridge-id c)              (gdn-algebraic-cartridge-rec-id c))
(def (gdn-cartridge-domain-tag c)      (gdn-algebraic-cartridge-rec-domain-tag c))
(def (gdn-cartridge-policy-seal c)     (gdn-algebraic-cartridge-rec-policy-seal c))
(def (gdn-cartridge-n-heads c)         (gdn-algebraic-cartridge-rec-n-heads c))
(def (gdn-cartridge-dk c)              (gdn-algebraic-cartridge-rec-dk c))
(def (gdn-cartridge-dv c)              (gdn-algebraic-cartridge-rec-dv c))
(def (gdn-cartridge-token-count c)     (gdn-algebraic-cartridge-rec-token-count c))
(def (gdn-cartridge-has-hard-reset? c) (gdn-algebraic-cartridge-rec-has-hard-reset? c))
(def (gdn-cartridge-a-f32 c)           (gdn-algebraic-cartridge-rec-a-f32 c))
(def (gdn-cartridge-b-f32 c)           (gdn-algebraic-cartridge-rec-b-f32 c))
(def (gdn-cartridge-lineage-ids c)     (gdn-algebraic-cartridge-rec-lineage-ids c))
(def (gdn-cartridge-content-seal c)    (gdn-algebraic-cartridge-rec-content-seal c))

(def (gdn-cartridge-f32-bytes (nh : :fixnum) (dk : :fixnum) (dv : :fixnum)) => :integer
  (* nh (+ (* dk dk) (* dk dv)) 4))

(def (%valid-id-dom-seal? cid dtag pseal) => :boolean
  (and (string? cid) (> (string-length cid) 0)
       (integer? dtag) (> dtag 0)
       (string? pseal) (> (string-length pseal) 0)))

(def (%valid-gdn-dims? nh dk dv) => :boolean
  (and (fixnum? nh) (fx>= nh 1)
       (fixnum? dk) (fx>= dk 16) (fx<= dk 256) (fx= (fxand dk 15) 0)
       (fixnum? dv) (fx>= dv 16) (fx<= dv 256) (fx= (fxand dv 15) 0)))

;; Exact IEEE-754 bit-level FNV-64 seal over cartridge metadata + `A_D` + `B_D`.
;; Detects any 1-bit flip in either operator matrix or any metadata field.
(def (compute-gdn-cartridge-seal cid dtag pseal nh dk dv tcnt reset? a-f32 b-f32 lineage) => :string
  (let* ((h0 (fnv64-string (gdn-cartridge-meta-string cid dtag pseal nh dk dv tcnt reset? lineage)))
         (h1 (gdn-fnv64-f32vector h0 a-f32))
         (h2 (gdn-fnv64-f32vector h1 b-f32)))
    (gdn-hex64 h2)))

;; Element-wise anti-forgery verification that `A == I_{d_k}` and `B == 0` across all heads
;; (`ADR-0120` / `REQ-CART-3`, prevents forged `token_count = 0, A != I` fast-path bypass).
(def (gdn-cartridge-exact-identity? cart)
  (let* ((nh (gdn-cartridge-n-heads cart))
         (dk (gdn-cartridge-dk cart))
         (dv (gdn-cartridge-dv cart))
         (af (gdn-cartridge-a-f32 cart))
         (bf (gdn-cartridge-b-f32 cart))
         (as (fx* dk dk))
         (bn (fx* nh (fx* dk dv))))
    (and (let blp ((i 0))
           (cond ((fx>= i bn) #t)
                 ((fl= (f32vector-ref bf i) 0.0) (blp (fx+ i 1)))
                 (else #f)))
         (let hlp ((h 0))
           (if (fx>= h nh)
             #t
             (let ((base (fx* h as)))
               (let rlp ((i 0))
                 (if (fx>= i dk)
                   (hlp (fx+ h 1))
                   (let clp ((j 0))
                     (if (fx>= j dk)
                       (rlp (fx+ i 1))
                       (let ((want (if (fx= i j) 1.0 0.0)))
                         (if (fl= (f32vector-ref af (fx+ base (fx+ (fx* i dk) j))) want)
                           (clp (fx+ j 1))
                           #f))))))))))))

(def (make-sealed-gdn-cartridge cid dtag pseal nh dk dv tcnt reset? a-f32 b-f32 lineage)
  (let ((seal (compute-gdn-cartridge-seal cid dtag pseal nh dk dv tcnt reset? a-f32 b-f32 lineage)))
    (make-gdn-algebraic-cartridge-rec
      cid dtag pseal nh dk dv tcnt (and reset? #t) a-f32 b-f32 lineage seal)))

;; Monoid identity element: `e = (I_{d_k}, 0_{d_k x d_v})`, `token-count = 0`.
(def (make-gdn-identity-cartridge (cid : :string)
                                  (nh : :fixnum) (dk : :fixnum) (dv : :fixnum)
                                  (dtag : :integer) (pseal : :string))
  (unless (and (%valid-id-dom-seal? cid dtag pseal) (%valid-gdn-dims? nh dk dv))
    (error "make-gdn-identity-cartridge: invalid dimensions or policy binding" cid nh dk dv dtag))
  (let* ((a-stride (fx* dk dk))
         (a (make-f32vector (fx* nh a-stride) 0.0))
         (b (make-f32vector (fx* nh (fx* dk dv)) 0.0)))
    (let hlp ((h 0))
      (when (fx< h nh)
        (let ((base (fx* h a-stride)))
          (let ilp ((i 0))
            (when (fx< i dk)
              (f32vector-set! a (fx+ base (fx+ (fx* i dk) i)) 1.0)
              (ilp (fx+ i 1)))))
        (hlp (fx+ h 1))))
    (make-sealed-gdn-cartridge cid dtag pseal nh dk dv 0 #f a b '())))

;; Fail-closed integrity & 64-bit `(domain_tag, policy_seal)` verification.
;; Returns `(values ok? code report-hash)`:
;;   - `400` invalid cartridge object / bad lengths
;;   - `422` FNV-64 content seal mismatch (even 1-bit float flip)
;;   - `403` tenant or policy seal mismatch (reports `u32_domain_collided`)
;;   - `200` valid & authenticated
(def (verify-gdn-cartridge-integrity cart expected-domain expected-policy-seal)
  (cond
   ((not (gdn-algebraic-cartridge-rec? cart))
    (values #f 400 (hash ("error" "not-a-gdn-cartridge"))))
   ((not (and (integer? expected-domain) (> expected-domain 0)
              (string? expected-policy-seal) (> (string-length expected-policy-seal) 0)))
    (values #f 400 (hash ("error" "invalid-expected-policy-binding"))))
   (else
    (let* ((cid    (gdn-cartridge-id cart))
           (dtag   (gdn-cartridge-domain-tag cart))
           (pseal  (gdn-cartridge-policy-seal cart))
           (nh     (gdn-cartridge-n-heads cart))
           (dk     (gdn-cartridge-dk cart))
           (dv     (gdn-cartridge-dv cart))
           (tcnt   (gdn-cartridge-token-count cart))
           (reset? (gdn-cartridge-has-hard-reset? cart))
           (af     (gdn-cartridge-a-f32 cart))
           (bf     (gdn-cartridge-b-f32 cart))
           (lin    (gdn-cartridge-lineage-ids cart))
           (stored (gdn-cartridge-content-seal cart)))
      (cond
       ((or (not (%valid-id-dom-seal? cid dtag pseal))
            (not (%valid-gdn-dims? nh dk dv))
            (not (f32vector? af)) (not (f32vector? bf))
            (not (fx= (f32vector-length af) (fx* nh (fx* dk dk))))
            (not (fx= (f32vector-length bf) (fx* nh (fx* dk dv)))))
        (values #f 400 (hash ("error" "malformed-cartridge-buffers"))))
       ((not (string=? stored
                       (compute-gdn-cartridge-seal cid dtag pseal nh dk dv tcnt reset? af bf lin)))
        (values #f 422 (hash ("error"        "cartridge-seal-tampered")
                             ("cartridge_id" cid))))
       ((or (not (= dtag expected-domain))
            (not (string=? pseal expected-policy-seal)))
        (let ((u32-col (and (not (= dtag expected-domain))
                            (= (gdn-u32-low dtag) (gdn-u32-low expected-domain)))))
          (values #f 403 (hash ("error"               "cartridge-policy-or-tenant-mismatch")
                               ("cartridge_id"        cid)
                               ("u32_domain_collided" u32-col)))))
       (else
        (values #t 200 (hash ("cartridge_id" cid)
                             ("domain_tag"   dtag)
                             ("policy_seal"  pseal)
                             ("token_count"  tcnt)
                             ("content_seal" stored)))))))))

(def (%copy-chunk-slice! (src : :f32vector) (dst : :f32vector)
                         (nh : :fixnum) (total-len : :fixnum)
                         (t0 : :fixnum) (clen : :fixnum) (width : :fixnum))
  (let hlp ((h 0))
    (when (fx< h nh)
      (let ((s-base (fx* (fx+ (fx* h total-len) t0) width))
            (d-base (fx* (fx* h clen) width))
            (cnt    (fx* clen width)))
        (let ilp ((i 0))
          (when (fx< i cnt)
            (f32vector-set! dst (fx+ d-base i) (f32vector-ref src (fx+ s-base i)))
            (ilp (fx+ i 1)))))
      (hlp (fx+ h 1)))))

(def (%vec-has-zero? (v : :f32vector) (n : :fixnum))
  (let lp ((i 0))
    (cond ((fx>= i n) #f)
          ((fl= (f32vector-ref v i) 0.0) #t)
          (else (lp (fx+ i 1))))))

;; Zero-C ARM64 NEON compiler for arbitrary-length document/module `D` (`L >= 0`).
;; Extracts exact left-affine operator `(A_D, B_D)` via `execute-gdn-wy-fused-smp!` (`ADR-0094`):
;;   - Pass 1 (`S_0 = 0`, `V = v-all`)       -> `B_D = Phi_D(0)`
;;   - Pass 2 (`S_0 = I_{d_k}`, `V = 0`)     -> `A_D = Phi_D(I; K, 0)` (in `ceil(dk/dv)` slabs;
;;                                              1 single slab when `dk == dv`!).
;; Returns `(values ok? code cartridge-or-error-hash stats-hash)`.
(def (compile-gdn-algebraic-cartridge-smp!
       (cid : :string)
       (nh : :fixnum) (seq-len : :fixnum) (dk : :fixnum) (dv : :fixnum)
       (k-all : :f32vector) (v-all : :f32vector)
       (alpha-all : :f32vector) (beta-all : :f32vector)
       (slab-pool : worker-slab-pool)
       domain-tag policy-seal
       chunk-size: (csize-in 32)
       desired-workers: (desired-w 0))
  (cond
   ((or (not (%valid-id-dom-seal? cid domain-tag policy-seal))
        (not (%valid-gdn-dims? nh dk dv))
        (not (fixnum? seq-len)) (fx< seq-len 0)
        (not (fixnum? csize-in)) (fx< csize-in 1) (fx> csize-in +gdn-wy-max-chunk+))
    (values #f 400 (hash ("error" "invalid-cartridge-compile-params")) #f))
   ((or (fx< (f32vector-length k-all) (fx* nh (fx* seq-len dk)))
        (fx< (f32vector-length v-all) (fx* nh (fx* seq-len dv)))
        (fx< (f32vector-length alpha-all) (fx* nh seq-len))
        (fx< (f32vector-length beta-all) (fx* nh seq-len)))
    (values #f 400 (hash ("error" "cartridge-input-buffer-too-small")) #f))
   ((fx= seq-len 0)
    (let ((id-c (make-gdn-identity-cartridge cid nh dk dv domain-tag policy-seal)))
      (values #t 200 id-c (hash ("compile_mode" 'identity-zero-tokens)
                                ("neon_calls" 0)
                                ("chunks" 0)
                                ("col_slabs" 0)
                                ("cartridge_bytes" (gdn-cartridge-f32-bytes nh dk dv))))))
   (else
    (let* ((a-stride  (fx* dk dk))
           (s-stride  (fx* dk dv))
           (a-out     (make-f32vector (fx* nh a-stride) 0.0))
           (b-out     (make-f32vector (fx* nh s-stride) 0.0))
           (col-slabs (fxquotient (fx+ dk (fx- dv 1)) dv))
           (reset?    (%vec-has-zero? alpha-all (fx* nh seq-len)))
           (neon-calls 0)
           (n-chunks  0)
           ;; Pre-allocate per-slab state vectors for A_D columns (`S_col = I[:, c0..c1)`).
           (a-slabs   (let ((v (make-vector col-slabs #f)))
                        (let slp ((sl 0))
                          (when (fx< sl col-slabs)
                            (let ((sv (make-f32vector (fx* nh s-stride) 0.0))
                                  (c0 (fx* sl dv)))
                              (let hlp ((h 0))
                                (when (fx< h nh)
                                  (let ((hbase (fx* h s-stride)))
                                    (let jlp ((j 0))
                                      (when (and (fx< j dv) (fx< (fx+ c0 j) dk))
                                        (let ((row (fx+ c0 j)))
                                          (f32vector-set! sv (fx+ hbase (fx+ (fx* row dv) j)) 1.0))
                                        (jlp (fx+ j 1)))))
                                  (hlp (fx+ h 1))))
                              (vector-set! v sl sv))
                            (slp (fx+ sl 1))))
                        v)))
      ;; Walk chunks `<= csize-in` sequentially through REAL NEON `execute-gdn-wy-fused-smp!`.
      (let clp ((t0 0))
        (when (fx< t0 seq-len)
          (let* ((clen  (fxmin csize-in (fx- seq-len t0)))
                 (plan  (compile-gdn-chunk-wave-plan nh clen dk dv #f desired-w))
                 (kc    (make-f32vector (fx* nh (fx* clen dk)) 0.0))
                 (qc    (make-f32vector (fx* nh (fx* clen dk)) 0.0))
                 (vc    (make-f32vector (fx* nh (fx* clen dv)) 0.0))
                 (vzero (make-f32vector (fx* nh (fx* clen dv)) 0.0))
                 (ac    (make-f32vector (fx* nh clen) 0.0))
                 (bc    (make-f32vector (fx* nh clen) 0.0))
                 (dc    (make-f32vector (fx* nh (fx* clen dv)) 0.0))
                 (oc    (make-f32vector (fx* nh (fx* clen dv)) 0.0)))
            (%copy-chunk-slice! k-all kc nh seq-len t0 clen dk)
            (%copy-chunk-slice! v-all vc nh seq-len t0 clen dv)
            (%copy-chunk-slice! alpha-all ac nh seq-len t0 clen 1)
            (%copy-chunk-slice! beta-all bc nh seq-len t0 clen 1)
            ;; Pass 1: advance `b-out` (`S_0 = 0`, real `vc`)
            (execute-gdn-wy-fused-smp! plan b-out qc kc vc ac bc dc oc slab-pool clen)
            (set! neon-calls (fx+ neon-calls 1))
            ;; Pass 2: advance each identity-column slab (`V = 0`)
            (let slp ((sl 0))
              (when (fx< sl col-slabs)
                (execute-gdn-wy-fused-smp!
                  plan (vector-ref a-slabs sl) qc kc vzero ac bc dc oc slab-pool clen)
                (set! neon-calls (fx+ neon-calls 1))
                (slp (fx+ sl 1))))
            (set! n-chunks (fx+ n-chunks 1))
            (clp (fx+ t0 clen)))))
      ;; Pack column slabs back into dense `[nh, dk, dk]` row-major `a-out`.
      (let slp ((sl 0))
        (when (fx< sl col-slabs)
          (let ((sv (vector-ref a-slabs sl))
                (c0 (fx* sl dv)))
            (let hlp ((h 0))
              (when (fx< h nh)
                (let ((abase (fx* h a-stride))
                      (sbase (fx* h s-stride)))
                  (let rlp ((i 0))
                    (when (fx< i dk)
                      (let ((arow (fx+ abase (fx* i dk)))
                            (srow (fx+ sbase (fx* i dv))))
                        (let jlp ((j 0))
                          (when (and (fx< j dv) (fx< (fx+ c0 j) dk))
                            (f32vector-set! a-out (fx+ arow (fx+ c0 j))
                                            (f32vector-ref sv (fx+ srow j)))
                            (jlp (fx+ j 1)))))
                      (rlp (fx+ i 1)))))
                (hlp (fx+ h 1)))))
          (slp (fx+ sl 1))))
      (let* ((cart (make-sealed-gdn-cartridge
                     cid domain-tag policy-seal nh dk dv seq-len reset?
                     a-out b-out (list cid)))
             (raw-kv-b (* nh seq-len (+ dk dv 2) 4))
             (cart-b   (gdn-cartridge-f32-bytes nh dk dv)))
        (values #t 200 cart
                (hash ("compile_mode"     'neon-chunked-wy-exact)
                      ("neon_calls"       neon-calls)
                      ("chunks"           n-chunks)
                      ("col_slabs"        col-slabs)
                      ("token_count"      seq-len)
                      ("has_hard_reset"   reset?)
                      ("raw_trace_bytes"  raw-kv-b)
                      ("cartridge_bytes"  cart-b)
                      ("content_seal"     (gdn-cartridge-content-seal cart)))))))))

(def (%matmul-head! (a : :f32vector) (aoff : :fixnum)
                    (b : :f32vector) (boff : :fixnum)
                    (c : :f32vector) (coff : :fixnum)
                    (add-bias :? :f32vector) (bias-off : :fixnum)
                    (m : :fixnum) (k : :fixnum) (n : :fixnum))
  (let ilp ((i 0))
    (when (fx< i m)
      (let ((ar (fx+ aoff (fx* i k)))
            (cr (fx+ coff (fx* i n)))
            (br0 (if add-bias (fx+ bias-off (fx* i n)) 0)))
        ;; Initialize output row with bias (or 0.0), then ikj-ordered cache-friendly FMA.
        (let zlp ((j 0))
          (when (fx< j n)
            (f32vector-set! c (fx+ cr j) (if add-bias (f32vector-ref add-bias (fx+ br0 j)) 0.0))
            (zlp (fx+ j 1))))
        (let klp ((p 0))
          (when (fx< p k)
            (let ((av (f32vector-ref a (fx+ ar p))))
              (unless (fl= av 0.0)
                (let ((brow (fx+ boff (fx* p n))))
                  (let jlp ((j 0))
                    (when (fx< j n)
                      (let ((ci (fx+ cr j)))
                        (f32vector-set! c ci (fl+ (f32vector-ref c ci)
                                                  (fl* av (f32vector-ref b (fx+ brow j))))))
                      (jlp (fx+ j 1)))))))
            (klp (fx+ p 1)))))
      (ilp (fx+ i 1)))))

(def (%f32-clone (v : :f32vector))
  (let* ((n (f32vector-length v))
         (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! c i (f32vector-ref v i))
        (lp (fx+ i 1))))
    c))

;; Associative affine monoid composition: `m1 |> m2 = (A_2 * A_1, A_2 * B_1 + B_2)`.
;; First feeds `m1`'s tokens, then `m2`'s tokens (`apply(m1 |> m2, S) == apply(m2, apply(m1, S))`).
;; Fail-closed: verifies integrity (`422`), exact 64-bit `(domain_tag, policy_seal)` (`403` incl.
;; `u32` collision), and matching `(n-heads, dk, dv)` (`400`).
;; Optional `slab-pool:` dispatches disjoint heads across True-SMP workers (`1W == NW` 0-ULP!).
(def (compose-gdn-cartridges m1 m2
                             new-id: (new-id #f)
                             slab-pool: (slab-pool #f))
  (if (or (not (gdn-algebraic-cartridge-rec? m1))
          (not (gdn-algebraic-cartridge-rec? m2)))
    (values #f 400 (hash ("error" "not-a-gdn-cartridge")))
    (let ((d1 (gdn-cartridge-domain-tag m1))
          (s1 (gdn-cartridge-policy-seal m1)))
      (let-values (((ok1 c1 r1) (verify-gdn-cartridge-integrity m1 d1 s1)))
        (if (not ok1)
          (values #f c1 r1)
          (let-values (((ok2 c2 r2) (verify-gdn-cartridge-integrity m2 d1 s1)))
            (if (not ok2)
              (values #f c2 r2)
              (let ((nh (gdn-cartridge-n-heads m1))
                    (dk (gdn-cartridge-dk m1))
                    (dv (gdn-cartridge-dv m1)))
                (if (not (and (fx= nh (gdn-cartridge-n-heads m2))
                              (fx= dk (gdn-cartridge-dk m2))
                              (fx= dv (gdn-cartridge-dv m2))))
                  (values #f 400 (hash ("error" "cartridge-dimension-mismatch")))
                  (let* ((cid  (if (and (string? new-id) (> (string-length new-id) 0))
                                 new-id
                                 (string-append "(" (gdn-cartridge-id m1) "|>" (gdn-cartridge-id m2) ")")))
                         (t1   (gdn-cartridge-token-count m1))
                         (t2   (gdn-cartridge-token-count m2))
                         (tot  (+ t1 t2))
                         (rst? (or (gdn-cartridge-has-hard-reset? m1)
                                   (gdn-cartridge-has-hard-reset? m2)))
                         (lin  (append (gdn-cartridge-lineage-ids m1)
                                       (gdn-cartridge-lineage-ids m2))))
                    (cond
                     ((and (= t1 0) (null? (gdn-cartridge-lineage-ids m1))
                           (gdn-cartridge-exact-identity? m1))
                      (values #t 200 (make-sealed-gdn-cartridge
                                       cid d1 s1 nh dk dv t2 (gdn-cartridge-has-hard-reset? m2)
                                       (%f32-clone (gdn-cartridge-a-f32 m2))
                                       (%f32-clone (gdn-cartridge-b-f32 m2))
                                       lin)))
                     ((and (= t2 0) (null? (gdn-cartridge-lineage-ids m2))
                           (gdn-cartridge-exact-identity? m2))
                      (values #t 200 (make-sealed-gdn-cartridge
                                       cid d1 s1 nh dk dv t1 (gdn-cartridge-has-hard-reset? m1)
                                       (%f32-clone (gdn-cartridge-a-f32 m1))
                                       (%f32-clone (gdn-cartridge-b-f32 m1))
                                       lin)))
                     (else
                      (let* ((as  (fx* dk dk))
                             (bs  (fx* dk dv))
                             (a1  (gdn-cartridge-a-f32 m1))
                             (b1  (gdn-cartridge-b-f32 m1))
                             (a2  (gdn-cartridge-a-f32 m2))
                             (b2  (gdn-cartridge-b-f32 m2))
                             (ao  (make-f32vector (fx* nh as) 0.0))
                             (bo  (make-f32vector (fx* nh bs) 0.0))
                             (run-h (lambda (h)
                                      (let ((ah (fx* h as)) (bh (fx* h bs)))
                                        (%matmul-head! a2 ah a1 ah ao ah #f 0 dk dk dk)
                                        (%matmul-head! a2 ah b1 bh bo bh b2 bh dk dk dv)))))
                        (if (and slab-pool (fx>= nh 2))
                          (dynamic-wave-execute-smp!
                            nh slab-pool (lambda (_w _s h) (run-h h)) nh 1)
                          (let hlp ((h 0))
                            (when (fx< h nh) (run-h h) (hlp (fx+ h 1)))))
                        (values #t 200
                                (make-sealed-gdn-cartridge
                                  cid d1 s1 nh dk dv tot rst? ao bo lin)))))))))))))))

;; Sequential left-to-right monoid fold: `((m1 |> m2) |> m3) ...`.
(def (compose-gdn-cartridges-list (carts : :list)
                                  new-id: (new-id #f)
                                  slab-pool: (slab-pool #f))
  (cond
   ((null? carts) (values #f 400 (hash ("error" "empty-cartridge-list"))))
   ((null? (cdr carts))
    (let* ((m (car carts))
           (d (gdn-cartridge-domain-tag m))
           (s (gdn-cartridge-policy-seal m)))
      (let-values (((ok? code rep) (verify-gdn-cartridge-integrity m d s)))
        (if ok? (values #t 200 m) (values #f code rep)))))
   (else
    (let lp ((acc (car carts)) (rest (cdr carts)))
      (if (null? rest)
        (if (and (string? new-id) (> (string-length new-id) 0))
          (values #t 200
                  (make-sealed-gdn-cartridge
                    new-id
                    (gdn-cartridge-domain-tag acc)
                    (gdn-cartridge-policy-seal acc)
                    (gdn-cartridge-n-heads acc)
                    (gdn-cartridge-dk acc)
                    (gdn-cartridge-dv acc)
                    (gdn-cartridge-token-count acc)
                    (gdn-cartridge-has-hard-reset? acc)
                    (gdn-cartridge-a-f32 acc)
                    (gdn-cartridge-b-f32 acc)
                    (gdn-cartridge-lineage-ids acc)))
          (values #t 200 acc))
        (let-values (((ok? code res)
                      (compose-gdn-cartridges acc (car rest) slab-pool: slab-pool)))
          (if (not ok?)
            (values #f code res)
            (lp res (cdr rest)))))))))

;; Balanced binary-tree divide-and-conquer reduction (`O(log N)` associative depth!).
;; Returns `(values ok? code cartridge-or-error tree-depth)`.
(def (compose-gdn-cartridges-tree-smp! (carts : :list)
                                       new-id: (new-id #f)
                                       slab-pool: (slab-pool #f))
  (if (null? carts)
    (values #f 400 (hash ("error" "empty-cartridge-list")) 0)
    (let* ((v (list->vector carts))
           (n (vector-length v)))
      (let reduce ((lo 0) (hi n))
        (let ((len (fx- hi lo)))
          (cond
           ((fx= len 1)
            (let* ((m (vector-ref v lo))
                   (d (gdn-cartridge-domain-tag m))
                   (s (gdn-cartridge-policy-seal m)))
              (let-values (((ok? code rep) (verify-gdn-cartridge-integrity m d s)))
                (if ok? (values #t 200 m 0) (values #f code rep 0)))))
           (else
            (let ((mid (fx+ lo (fxquotient len 2))))
              (let-values (((lok lcode lm ld) (reduce lo mid)))
                (if (not lok)
                  (values #f lcode lm ld)
                  (let-values (((rok rcode rm rd) (reduce mid hi)))
                    (if (not rok)
                      (values #f rcode rm rd)
                      (let ((label (and (fx= lo 0) (fx= hi n) new-id)))
                        (let-values (((cok ccode cm)
                                      (compose-gdn-cartridges lm rm new-id: label slab-pool: slab-pool)))
                          (if cok
                            (values #t 200 cm (fx+ 1 (fxmax ld rd)))
                            (values #f ccode cm (fx+ 1 (fxmax ld rd))))))))))))))))))

;; Mount algebraic cartridge onto live GDN state `s-f32`: `S_out = A_D * S_0 + B_D`.
;; Fails closed (`400`/`403`/`422`) with `0-ULP` untouched `s-f32`; `commit?: #f` performs
;; full authentication & seal check with `state_mutated: #f` (`0-ULP` readonly probe).
(def (apply-gdn-cartridge-to-state! cart (s-f32 : :f32vector)
                                    expected-domain expected-policy-seal
                                    commit?: (commit? #t)
                                    slab-pool: (slab-pool #f))
  (let-values (((ok? code rep) (verify-gdn-cartridge-integrity cart expected-domain expected-policy-seal)))
    (if (not ok?)
      (begin
        (hash-put! rep "state_mutated" #f)
        (values #f code rep))
      (let* ((nh (gdn-cartridge-n-heads cart))
             (dk (gdn-cartridge-dk cart))
             (dv (gdn-cartridge-dv cart))
             (need (fx* nh (fx* dk dv))))
        (if (fx< (f32vector-length s-f32) need)
          (values #f 400 (hash ("error" "state-buffer-too-small") ("state_mutated" #f)))
          (if (not commit?)
            (values #t 200 (hash ("status"        'readonly-aborted)
                                 ("cartridge_id"  (gdn-cartridge-id cart))
                                 ("token_count"   (gdn-cartridge-token-count cart))
                                 ("lineage_ids"   (gdn-cartridge-lineage-ids cart))
                                 ("content_seal"  (gdn-cartridge-content-seal cart))
                                 ("state_mutated" #f)))
            (let* ((as   (fx* dk dk))
                   (bs   (fx* dk dv))
                   (af   (gdn-cartridge-a-f32 cart))
                   (bf   (gdn-cartridge-b-f32 cart))
                   (tmp  (make-f32vector need 0.0))
                   (run-h (lambda (h)
                            (%matmul-head! af (fx* h as) s-f32 (fx* h bs)
                                           tmp (fx* h bs) bf (fx* h bs) dk dk dv))))
              (if (and slab-pool (fx>= nh 2))
                (dynamic-wave-execute-smp! nh slab-pool (lambda (_w _s h) (run-h h)) nh 1)
                (let hlp ((h 0))
                  (when (fx< h nh) (run-h h) (hlp (fx+ h 1)))))
              (let cp ((i 0))
                (when (fx< i need)
                  (f32vector-set! s-f32 i (f32vector-ref tmp i))
                  (cp (fx+ i 1))))
              (values #t 200 (hash ("status"        'mounted)
                                   ("cartridge_id"  (gdn-cartridge-id cart))
                                   ("domain_tag"    expected-domain)
                                   ("policy_seal"   expected-policy-seal)
                                   ("token_count"   (gdn-cartridge-token-count cart))
                                   ("lineage_ids"   (gdn-cartridge-lineage-ids cart))
                                   ("content_seal"  (gdn-cartridge-content-seal cart))
                                   ("state_mutated" #t))))))))))

;; Compact row-symmetric `Q8_0` cartridge quantization (delegated to `gdn-cartridge-q8-codec.ss`).
(def (quantize-gdn-cartridge-q8 cart)
  (let ((d (gdn-cartridge-domain-tag cart))
        (s (gdn-cartridge-policy-seal cart)))
    (let-values (((ok? code rep) (verify-gdn-cartridge-integrity cart d s)))
      (if (not ok?)
        (values #f code rep)
        (values #t 200
                (pack-gdn-cartridge-q8
                  (gdn-cartridge-id cart) d s
                  (gdn-cartridge-n-heads cart) (gdn-cartridge-dk cart) (gdn-cartridge-dv cart)
                  (gdn-cartridge-token-count cart) (gdn-cartridge-has-hard-reset? cart)
                  (gdn-cartridge-a-f32 cart) (gdn-cartridge-b-f32 cart)
                  (gdn-cartridge-lineage-ids cart) (gdn-cartridge-content-seal cart)))))))

;; Fail-closed dequantization of sealed `Q8_0` cartridge (`422` tamper, `403` tenant/policy).
(def (dequantize-gdn-cartridge-q8 q8c expected-domain expected-policy-seal)
  (unpack-gdn-cartridge-q8 q8c expected-domain expected-policy-seal make-sealed-gdn-cartridge))
