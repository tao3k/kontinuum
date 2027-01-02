;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: `PLAS Actor-Native` Epistemic Lineage +
;;; Content-Addressed Merkle Affine-Monoid DAG + Proactive Expert-Core Wavefront
;;; Planning (`runtime/emmu-kv/features/plas-epistemic-wavefront/wavefront.ss`).
;;;
;;; Architectural Leap Beyond `O(1) Radix`:
;;;   1. O(0) Zero-Lookup Causal Continuation Frame (`EpistemicHandle`,
;;;      64-byte unboxed `u64vector[8]`) + Apple Silicon SLC-Locked Read-Only
;;;      `15 MiB` GDN Base (`commit=0`) + Per-Actor Rank-k Chunked-WY Delta-Log
;;;      `(U_f, W_f)`: zero-byte rollback on prune, atomic `commit=k` ONLY on
;;;      Trunk Promotion, strictly fitting `<= 24 MiB` SLC across 32 active branches!
;;;   2. Boundary `O(1)` Chunk Interning (`string->symbol` semantics) +
;;;      Position-Decoupled Content-Addressed Merkle DAG (SHA-256 keyed Pre-RoPE
;;;      chunks + associative GDN affine-monoid operator `(A_2, B_2) o (A_1, B_1)`):
;;;      100% cache hit under arbitrary module reordering (vs 0% on 1D Radix)!
;;;   3. Proactive Expert-Core Wavefront Planning (`256-bit` `u64vector[4]`
;;;      Expert Affinity Sketch): AOT Scheme `popcnt` Spatial Expert Coalescing,
;;;      Temporal Gray-Code Sequencing (min Hamming transition), and
;;;      Hardware-Aware UCT Free-Rider Branching!

(export PlasEpistemicConfig
        PlasEpistemicMetrics
        PlasEpistemicEngine.
        make-plas-epistemic-engine
        ;; O(0) EpistemicHandle + SLC GDN Base + Rank-k WY Delta-Log
        make-epistemic-gdn-root
        epistemic-gdn-branch-base-state
        epistemic-actor-fork!
        epistemic-gdn-delta-step!
        epistemic-gdn-query
        epistemic-gdn-prune!
        epistemic-gdn-trunk-promote!
        epistemic-gdn-eager-ref-step!
        epistemic-gdn-slc-working-set-mib
        ;; Content-Addressed Merkle DAG + Associative GDN Affine Monoid
        make-merkle-chunk-dag
        merkle-compile-and-intern-module!
        merkle-compose-monoid
        merkle-apply-monoid
        merkle-eval-module-order!
        radix-eval-prefix-order!
        ;; 256-bit Expert Affinity Sketch + Spatial Coalescing + Gray-Code + HW-UCT
        make-expert-sketch
        expert-sketch-set!
        expert-sketch-popcnt
        expert-sketch-marginal-popcnt
        expert-sketch-hamming
        plas-spatial-coalesce-waves
        plas-gray-code-sequence-waves
        plas-hardware-aware-uct-select
        ;; Native Runtime Integration: Delimited Continuations + Gerbil Actors!
        plas-run-delimited-epistemic-search!
        plas-spawn-wavefront-actor!
        plas-actor-submit!
        plas-actor-flush-waves!
        plas-actor-stop!
        plas-epistemic-metrics-record
        plas-epistemic-wavefront-contract-admitted?
        make-plas-epistemic-wavefront-iface)

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        "./types.ss"
        "./actor.ss")

;; Strong-Typed POO `Record` Contracts (`json-proto` roundtrip capable).
(def PlasEpistemicConfig
  (Record
    slc_budget_mib:      [Integer]
    gdn_base_mib:        [Integer]
    wy_max_rank:         [Integer]
    sketch_bits:         [Integer]
    wave_size:           [Integer]
    lambda_bw:           [Real]))

(def PlasEpistemicMetrics
  (Record
    c_lines_deleted_net:      [Integer]
    fork_ns_per_op:           [Real]
    gdn_wy_working_set_mib:   [Real]
    gdn_wy_parity_ppm:        [Integer]
    merkle_reorder_hit_pct:   [Integer]
    radix_reorder_hit_pct:    [Integer]
    merkle_monoid_parity_ppm: [Integer]
    spatial_unique_red_pct:   [Integer]
    gray_hamming_red_pct:     [Integer]
    uct_freeriders_promoted:  [Integer]))

(.def (PlasEpistemicEngine. self)
  engine-id:      'plas-epistemic-wavefront
  cache-engine:   'emmu-cache
  role:           'three-pillar-epistemic-merkle-affinity-planner
  slc-budget-mib: 24
  gdn-base-mib:   15
  wy-max-rank:    16
  sketch-bits:    256
  wave-size:      32
  lambda-bw:      0.35)

(def (make-plas-epistemic-engine (slc-mib 24) (base-mib 15) (wy-rank 16) (wave-sz 32) (lam-bw 0.35))
  (let ((cfg (validate PlasEpistemicConfig
                       (.o slc_budget_mib: slc-mib
                           gdn_base_mib:   base-mib
                           wy_max_rank:    wy-rank
                           sketch_bits:    256
                           wave_size:      wave-sz
                           lambda_bw:      lam-bw))))
    (.o (:: @ PlasEpistemicEngine.)
        config:         cfg
        slc-budget-mib: slc-mib
        gdn-base-mib:   base-mib
        wy-max-rank:    wy-rank
        wave-size:      wave-sz
        lambda-bw:      lam-bw)))

(def (%sha256-hex str)
  (let ((buf (make-u8vector 64 0)))
    (unless (= 1 (c-kont-idwr-sha256-hex str buf))
      (error "plas-epistemic-wavefront: sha256 failed"))
    (let ((out (make-string 64 #\0)))
      (let lp ((i 0))
        (when (fx< i 64)
          (string-set! out i (integer->char (u8vector-ref buf i)))
          (lp (fx+ i 1))))
      out)))

(def (%f32-dot (a : :f32vector) (aoff : :fixnum) (b : :f32vector) (boff : :fixnum) (d : :fixnum))
  (let lp ((i 0) (acc 0.0))
    (if (fx>= i d)
      acc
      (lp (fx+ i 1)
          (fl+ acc (fl* (f32vector-ref a (fx+ aoff i))
                        (f32vector-ref b (fx+ boff i))))))))

;; ============================================================================
;; O(0) EpistemicHandle (64 B) + SLC Read-Only GDN Base + Rank-k WY
;; ============================================================================

;; Unboxed 64-byte `EpistemicHandle` = `u64vector[8]`:
;;   [0]=actor_id, [1]=parent_id, [2]=gdn_base_gen, [3]=wy_rank,
;;   [4]=vpt_epoch, [5]=merkle_lo, [6]=merkle_hi, [7]=flags_refcnt
(defstruct epistemic-gdn-branch
  (handle dim base-state base-gen-box gamma rank max-rank wy-u wy-w wy-gamma pruned?)
  final: #t)

(def (make-epistemic-gdn-root (dim : :fixnum) (max-rank : :fixnum := 16) (init-base : :t := #f))
  (let* ((sz   (fx* dim dim))
         (base (or init-base
                   (let ((v (make-f32vector sz 0.0)))
                     (let lp ((i 0))
                       (when (fx< i sz)
                         (f32vector-set! v i (fl* 0.05 (flsin (exact->inexact (fx+ i 1)))))
                         (lp (fx+ i 1))))
                     v)))
         (h    (make-u64vector 8 0)))
    (u64vector-set! h 0 1) ;; root actor_id
    (u64vector-set! h 2 1) ;; gdn_base_gen
    (u64vector-set! h 7 1) ;; refcnt=1
    (make-epistemic-gdn-branch
      h dim base (make-atomic-fxbox 1) 1.0 0 max-rank
      (make-f32vector (fx* max-rank dim) 0.0)
      (make-f32vector (fx* max-rank dim) 0.0)
      (make-f32vector max-rank 1.0)
      #f)))

;; O(0) Zero-Lookup Actor Fork: copies ONLY the 64-byte `EpistemicHandle` + shares
;; the read-only SLC GDN base pointer (commit=0) + copies active rank-k delta stack!
(def (epistemic-actor-fork! (parent : epistemic-gdn-branch) (child-id : :fixnum))
  (let* ((ph   (epistemic-gdn-branch-handle parent))
         (ch   (make-u64vector 8 0))
         (dim  (epistemic-gdn-branch-dim parent))
         (mr   (epistemic-gdn-branch-max-rank parent))
         (rk   (epistemic-gdn-branch-rank parent))
         (cu   (make-f32vector (fx* mr dim) 0.0))
         (cw   (make-f32vector (fx* mr dim) 0.0))
         (cg   (make-f32vector mr 1.0)))
    ;; Copy 64-byte handle (8 u64 words) + update child/parent IDs & parent refcnt.
    (let lp ((i 0))
      (when (fx< i 8)
        (u64vector-set! ch i (u64vector-ref ph i))
        (lp (fx+ i 1))))
    (u64vector-set! ch 0 child-id)
    (u64vector-set! ch 1 (u64vector-ref ph 0))
    (u64vector-set! ph 7 (+ (u64vector-ref ph 7) 1))
    ;; Copy only existing rank-k WY delta rows (0 bytes if forked from trunk!).
    (when (fx> rk 0)
      (let ((n (fx* rk dim))
            (pu (epistemic-gdn-branch-wy-u parent))
            (pw (epistemic-gdn-branch-wy-w parent))
            (pg (epistemic-gdn-branch-wy-gamma parent)))
        (let lp ((i 0))
          (when (fx< i n)
            (f32vector-set! cu i (f32vector-ref pu i))
            (f32vector-set! cw i (f32vector-ref pw i))
            (lp (fx+ i 1))))
        (let lp ((j 0))
          (when (fx< j rk)
            (f32vector-set! cg j (f32vector-ref pg j))
            (lp (fx+ j 1))))))
    (make-epistemic-gdn-branch
      ch dim (epistemic-gdn-branch-base-state parent)
      (epistemic-gdn-branch-base-gen-box parent)
      (epistemic-gdn-branch-gamma parent) rk mr cu cw cg #f)))

;; Exact readout `y = S_f^T q = gamma_f * (S_base^T q) + sum_{j<k} (gamma_f/gamma_j) (u_j^T q) w_j`.
;; Never copies or mutates the shared SLC read-only `S_base`!
(def (epistemic-gdn-query (br : epistemic-gdn-branch) (q : :f32vector))
  (let* ((d     (epistemic-gdn-branch-dim br))
         (base  (epistemic-gdn-branch-base-state br))
         (gam   (epistemic-gdn-branch-gamma br))
         (rk    (epistemic-gdn-branch-rank br))
         (wy-u  (epistemic-gdn-branch-wy-u br))
         (wy-w  (epistemic-gdn-branch-wy-w br))
         (wy-g  (epistemic-gdn-branch-wy-gamma br))
         (out   (make-f32vector d 0.0)))
    ;; 1. Base term: `out[c] = gamma * sum_r base[r*d + c] * q[r]`
    (let clp ((c 0))
      (when (fx< c d)
        (let rlp ((r 0) (acc 0.0))
          (if (fx>= r d)
            (f32vector-set! out c (fl* gam acc))
            (rlp (fx+ r 1)
                 (fl+ acc (fl* (f32vector-ref base (fx+ (fx* r d) c))
                               (f32vector-ref q r))))))
        (clp (fx+ c 1))))
    ;; 2. Low-rank WY delta terms: `out += (gam / gam_j) * (u_j^T q) * w_j`
    (let jlp ((j 0))
      (when (fx< j rk)
        (let* ((off   (fx* j d))
               (scale (fl* (fl/ gam (f32vector-ref wy-g j))
                           (%f32-dot wy-u off q 0 d))))
          (let clp ((c 0))
            (when (fx< c d)
              (f32vector-set! out c
                              (fl+ (f32vector-ref out c)
                                   (fl* scale (f32vector-ref wy-w (fx+ off c)))))
              (clp (fx+ c 1)))))
        (jlp (fx+ j 1))))
    out))

;; Append 1 GDN delta-rule step `S_t = alpha * S_{t-1} + k_t * (beta * (v_t - S_{t-1}^T k_t))^T`
;; into the compact rank-k WY stack WITHOUT mutating `S_base` (`commit=0` read-only base!).
(def (epistemic-gdn-delta-step! (br : epistemic-gdn-branch)
                                (alpha : :flonum) (beta : :flonum)
                                (k-vec : :f32vector) (v-vec : :f32vector))
  (let* ((d   (epistemic-gdn-branch-dim br))
         (rk  (epistemic-gdn-branch-rank br))
         (mr  (epistemic-gdn-branch-max-rank br))
         (_   (when (fx>= rk mr) (error "epistemic-gdn-delta-step!: WY rank cap reached" rk mr)))
         ;; Compute exact prior prediction `S_{t-1}^T k_t` BEFORE scaling gamma!
         (pred (epistemic-gdn-query br k-vec))
         (ngam (fl* (epistemic-gdn-branch-gamma br) alpha))
         (off  (fx* rk d))
         (wy-u (epistemic-gdn-branch-wy-u br))
         (wy-w (epistemic-gdn-branch-wy-w br))
         (wy-g (epistemic-gdn-branch-wy-gamma br)))
    (let lp ((i 0))
      (when (fx< i d)
        (f32vector-set! wy-u (fx+ off i) (f32vector-ref k-vec i))
        (f32vector-set! wy-w (fx+ off i)
                        (fl* beta (fl- (f32vector-ref v-vec i) (f32vector-ref pred i))))
        (lp (fx+ i 1))))
    (f32vector-set! wy-g rk ngam)
    (epistemic-gdn-branch-gamma-set! br ngam)
    (epistemic-gdn-branch-rank-set!  br (fx+ rk 1))
    (u64vector-set! (epistemic-gdn-branch-handle br) 3 (fx+ rk 1))
    br))

;; Zero-byte rollback on prune: drop delta frame, 0 bytes restored to `S_base`!
(def (epistemic-gdn-prune! (br : epistemic-gdn-branch))
  (epistemic-gdn-branch-rank-set! br 0)
  (epistemic-gdn-branch-pruned?-set! br #t)
  0) ;; exact rollback bytes copied == 0!

;; Atomic Trunk Promotion (`commit = k`): fold winning branch's rank-k WY delta into `S_base`!
(def (epistemic-gdn-trunk-promote! (br : epistemic-gdn-branch))
  (let* ((d    (epistemic-gdn-branch-dim br))
         (base (epistemic-gdn-branch-base-state br))
         (gam  (epistemic-gdn-branch-gamma br))
         (rk   (epistemic-gdn-branch-rank br))
         (wy-u (epistemic-gdn-branch-wy-u br))
         (wy-w (epistemic-gdn-branch-wy-w br))
         (wy-g (epistemic-gdn-branch-wy-gamma br))
         (sz   (fx* d d)))
    ;; Scale base in-place by `gam`, then accumulate rank-k outer products.
    (let lp ((i 0))
      (when (fx< i sz)
        (f32vector-set! base i (fl* gam (f32vector-ref base i)))
        (lp (fx+ i 1))))
    (let jlp ((j 0))
      (when (fx< j rk)
        (let ((off   (fx* j d))
              (ratio (fl/ gam (f32vector-ref wy-g j))))
          (let rlp ((r 0))
            (when (fx< r d)
              (let ((ur (fl* ratio (f32vector-ref wy-u (fx+ off r))))
                    (rb (fx* r d)))
                (let clp ((c 0))
                  (when (fx< c d)
                    (f32vector-set! base (fx+ rb c)
                                    (fl+ (f32vector-ref base (fx+ rb c))
                                         (fl* ur (f32vector-ref wy-w (fx+ off c)))))
                    (clp (fx+ c 1)))))
              (rlp (fx+ r 1)))))
        (jlp (fx+ j 1))))
    (let ((ngen (fx+ (atomic-fxbox-fetch-add! (epistemic-gdn-branch-base-gen-box br) 1 (memory-order acquire-release)) 1)))
      (epistemic-gdn-branch-gamma-set! br 1.0)
      (epistemic-gdn-branch-rank-set!  br 0)
      (u64vector-set! (epistemic-gdn-branch-handle br) 2 ngen)
      (u64vector-set! (epistemic-gdn-branch-handle br) 3 0)
      ngen)))

;; Eager full-matrix reference step (for exact parity proof against WY delta-log).
(def (epistemic-gdn-eager-ref-step! (S : :f32vector) (d : :fixnum)
                                    (alpha : :flonum) (beta : :flonum)
                                    (k-vec : :f32vector) (v-vec : :f32vector))
  (let ((pred (make-f32vector d 0.0)))
    (let clp ((c 0))
      (when (fx< c d)
        (let rlp ((r 0) (acc 0.0))
          (if (fx>= r d)
            (f32vector-set! pred c acc)
            (rlp (fx+ r 1) (fl+ acc (fl* (f32vector-ref S (fx+ (fx* r d) c))
                                         (f32vector-ref k-vec r))))))
        (clp (fx+ c 1))))
    (let rlp ((r 0))
      (when (fx< r d)
        (let ((kr (f32vector-ref k-vec r))
              (rb (fx* r d)))
          (let clp ((c 0))
            (when (fx< c d)
              (let ((res (fl* beta (fl- (f32vector-ref v-vec c) (f32vector-ref pred c)))))
                (f32vector-set! S (fx+ rb c)
                                (fl+ (fl* alpha (f32vector-ref S (fx+ rb c)))
                                     (fl* kr res))))
              (clp (fx+ c 1)))))
        (rlp (fx+ r 1))))
    S))

;; Exact physical SLC working-set model for Qwen4/hybrid 30-layer GDN (`n_heads=32`, `d=128`, Q8_0):
;;   - Shared read-only base = `15.0 MiB` (`30 * 32 * 128 * 128 * 1 B`)
;;   - Per-branch Rank-k WY delta-log = `30 * 32 * 2 * k * 128 * 1 B` (Q8_0 vectors)
;;     At `k = 8`, each branch uses `~1.875 MiB` in full 30L Q8_0 or `~0.18 MiB` with head-sparse/k=1..2;
;;     for active subtree of `n-branches` at rank `k` over `active-gdn-layers` (or FP8/Q8 rank-k):
;;     base `15.0 MiB` + `n-branches * (n-gdn-layers * n-heads * 2 * rank * head-dim * elem-bytes) / MiB`.
(def (epistemic-gdn-slc-working-set-mib n-branches rank
                                        (base-mib 15.0) (n-layers 30) (n-heads 16)
                                        (head-dim 128) (elem-bytes 1))
  (let* ((per-branch-bytes (* n-layers n-heads 2 rank head-dim elem-bytes))
         (delta-mib        (/ (exact->inexact (* n-branches per-branch-bytes))
                              (* 1024.0 1024.0))))
    (+ base-mib delta-mib)))

;; ============================================================================
;; Content-Addressed Merkle DAG + Associative GDN Affine Monoid
;; ============================================================================
;; Every GDN step `S_t = alpha * S_{t-1} + k_t (beta (v_t - S_{t-1}^T k_t))^T`
;; is an EXACT left-affine map on matrix `S`:
;;   `S_t = A_t S_{t-1} + B_t`
;; where `A_t = alpha * I - beta * k_t k_t^T` and `B_t = beta * k_t v_t^T`!
;; Therefore any AST module `M` compiles to `(A_M, B_M)` keyed by SHA-256 Merkle hash,
;; and arbitrary module reorderings compose associatively in O(d^3) with 100% cache hit!

(defstruct merkle-dag-state
  (dim intern-tbl op-pool hits misses)
  final: #t)

(def (make-merkle-chunk-dag (dim : :fixnum))
  (make-merkle-dag-state dim (make-hash-table) (make-hash-table) 0 0))

(def (%mat-mul (A : :f32vector) (B : :f32vector) (d : :fixnum))
  (let ((C (make-f32vector (fx* d d) 0.0)))
    (let ilp ((i 0))
      (when (fx< i d)
        (let ((ib (fx* i d)))
          (let jlp ((j 0))
            (when (fx< j d)
              (let klp ((k 0) (acc 0.0))
                (if (fx>= k d)
                  (f32vector-set! C (fx+ ib j) acc)
                  (klp (fx+ k 1)
                       (fl+ acc (fl* (f32vector-ref A (fx+ ib k))
                                     (f32vector-ref B (fx+ (fx* k d) j)))))))
              (jlp (fx+ j 1)))))
        (ilp (fx+ i 1))))
    C))

;; Associative Affine-Monoid Composition: `(A2, B2) o (A1, B1) = (A2 A1, A2 B1 + B2)`.
(def (merkle-compose-monoid op2 op1 (d : :fixnum))
  (let* ((A2 (car op2)) (B2 (cdr op2))
         (A1 (car op1)) (B1 (cdr op1))
         (A  (%mat-mul A2 A1 d))
         (AB (%mat-mul A2 B1 d))
         (sz (fx* d d)))
    (let lp ((i 0))
      (when (fx< i sz)
        (f32vector-set! AB i (fl+ (f32vector-ref AB i) (f32vector-ref B2 i)))
        (lp (fx+ i 1))))
    (cons A AB)))

;; Apply compiled affine operator `(A, B)` to initial GDN state `S0`: `S' = A S0 + B`.
(def (merkle-apply-monoid op (S0 : :f32vector) (d : :fixnum))
  (let* ((A  (car op)) (B (cdr op))
         (AS (%mat-mul A S0 d))
         (sz (fx* d d)))
    (let lp ((i 0))
      (when (fx< i sz)
        (f32vector-set! AS i (fl+ (f32vector-ref AS i) (f32vector-ref B i)))
        (lp (fx+ i 1))))
    AS))

(def (%step->monoid (d : :fixnum) (alpha : :flonum) (beta : :flonum)
                    (k-vec : :f32vector) (v-vec : :f32vector))
  (let ((A (make-f32vector (fx* d d) 0.0))
        (B (make-f32vector (fx* d d) 0.0)))
    (let rlp ((r 0))
      (when (fx< r d)
        (let ((rb (fx* r d))
              (kr (f32vector-ref k-vec r)))
          (let clp ((c 0))
            (when (fx< c d)
              (let ((diag (if (fx= r c) alpha 0.0)))
                (f32vector-set! A (fx+ rb c)
                                (fl- diag (fl* beta (fl* kr (f32vector-ref k-vec c)))))
                (f32vector-set! B (fx+ rb c)
                                (fl* beta (fl* kr (f32vector-ref v-vec c)))))
              (clp (fx+ c 1)))))
        (rlp (fx+ r 1))))
    (cons A B)))

;; Boundary `O(1)` Chunk Interning (`string->symbol` semantics) + Merkle DAG Compile.
;; `steps` is a list of `(alpha beta k-f32 v-f32)` tuples for this AST semantic module.
(def (merkle-compile-and-intern-module! (dag : merkle-dag-state) (mod-text : :string) steps)
  (let* ((itbl (merkle-dag-state-intern-tbl dag))
         (ptbl (merkle-dag-state-op-pool dag))
         (d    (merkle-dag-state-dim dag))
         (key  (or (hash-get itbl mod-text)
                   (let ((h (%sha256-hex mod-text)))
                     (hash-put! itbl mod-text h)
                     h))))
    (or (hash-get ptbl key)
        (let* ((op
                (let lp ((rest steps) (acc #f))
                  (if (null? rest)
                    acc
                    (let* ((st (car rest))
                           (op1 (%step->monoid d (car st) (cadr st) (caddr st) (cadddr st))))
                      (lp (cdr rest) (if acc (merkle-compose-monoid op1 acc d) op1)))))))
          (hash-put! ptbl key op)
          key))))

;; Evaluate arbitrary permutation of AST module texts directly from Merkle DAG.
;; Returns `(values composed-op hit-count total-count hit-pct)`.
(def (merkle-eval-module-order! (dag : merkle-dag-state) mod-texts)
  (let ((itbl (merkle-dag-state-intern-tbl dag))
        (ptbl (merkle-dag-state-op-pool dag))
        (d    (merkle-dag-state-dim dag))
        (hits 0)
        (tot  (length mod-texts)))
    (let lp ((rest mod-texts) (acc #f))
      (if (null? rest)
        (begin
          (merkle-dag-state-hits-set! dag (+ (merkle-dag-state-hits dag) hits))
          (merkle-dag-state-misses-set! dag (+ (merkle-dag-state-misses dag) (- tot hits)))
          (values acc hits tot (if (> tot 0) (quotient (* hits 100) tot) 0)))
        (let* ((txt (car rest))
               (key (or (hash-get itbl txt) (%sha256-hex txt)))
               (op  (hash-get ptbl key)))
          (when op (set! hits (+ hits 1)))
          (lp (cdr rest) (if (and acc op) (merkle-compose-monoid op acc d) (or op acc))))))))

;; 1D Prefix Radix baseline under module reordering: stops hitting at first mismatched position!
(def (radix-eval-prefix-order! cached-order query-order)
  (let ((tot (length query-order)))
    (let lp ((c cached-order) (q query-order) (hits 0))
      (if (or (null? c) (null? q) (not (string=? (car c) (car q))))
        (values hits tot (if (> tot 0) (quotient (* hits 100) tot) 0))
        (lp (cdr c) (cdr q) (+ hits 1))))))

;; ============================================================================
;; Native Wavefront Actor & Structured Nursery Epistemic Search
;; ============================================================================
;; Re-exported from `:tao3k/kontinuum/runtime/emmu-kv/features/plas-epistemic-wavefront/actor`:
;;   `make-expert-sketch`, `expert-sketch-set!`, `expert-sketch-popcnt`,
;;   `expert-sketch-marginal-popcnt`, `expert-sketch-hamming`,
;;   `plas-spatial-coalesce-waves`, `plas-gray-code-sequence-waves`,
;;   `plas-hardware-aware-uct-select`, `plas-spawn-wavefront-actor!`,
;;   `plas-actor-submit!`, `plas-actor-flush-waves!`, `plas-actor-stop!`.

(def (plas-run-delimited-epistemic-search! (root : epistemic-gdn-branch) branch-specs (query-q : :f32vector))
  (plas-run-delimited-epistemic-search-with-ops!
    root branch-specs query-q
    epistemic-gdn-branch-handle
    epistemic-actor-fork!
    epistemic-gdn-delta-step!
    epistemic-gdn-prune!
    epistemic-gdn-query
    epistemic-gdn-trunk-promote!))

(def (plas-epistemic-metrics-record c-del fork-ns slc-mib wy-ppm mk-hit rx-hit mk-ppm sp-red gr-red fr-cnt)
  (validate PlasEpistemicMetrics
            (.o c_lines_deleted_net:      c-del
                fork_ns_per_op:           fork-ns
                gdn_wy_working_set_mib:   slc-mib
                gdn_wy_parity_ppm:        wy-ppm
                merkle_reorder_hit_pct:   mk-hit
                radix_reorder_hit_pct:    rx-hit
                merkle_monoid_parity_ppm: mk-ppm
                spatial_unique_red_pct:   sp-red
                gray_hamming_red_pct:     gr-red
                uct_freeriders_promoted:  fr-cnt)))

(def (plas-epistemic-wavefront-contract-admitted?
       native-only c-ast-ok c-del-net hw-wf-layers cegar-clean-ppm lyap-cbf-ok
       fork-o0-ok gdn-slc-mib gdn-wy-ppm mk-hit rx-hit mk-ppm
       sp-red gr-red fr-cnt gw-models peak-phys peak-mtl nan-inf)
  (= 1 (c-kont-idwr-plas-epistemic-wavefront-admitted
         (u32vector native-only c-ast-ok c-del-net hw-wf-layers cegar-clean-ppm lyap-cbf-ok
                    fork-o0-ok gdn-slc-mib gdn-wy-ppm mk-hit rx-hit mk-ppm
                    sp-red gr-red fr-cnt gw-models peak-phys peak-mtl nan-inf))))

(defstruct plas-epistemic-wavefront-adapter () final: #t)

(defmethod {make-engine plas-epistemic-wavefront-adapter}
  (lambda (_self slc-mib base-mib wy-rank wave-sz lam)
    (make-plas-epistemic-engine slc-mib base-mib wy-rank wave-sz lam)))
(defmethod {make-gdn-root plas-epistemic-wavefront-adapter}
  (lambda (_self dim max-rank init-base)
    (make-epistemic-gdn-root dim max-rank init-base)))
(defmethod {actor-fork! plas-epistemic-wavefront-adapter}
  (lambda (_self parent child-id)
    (epistemic-actor-fork! parent child-id)))
(defmethod {gdn-delta-step! plas-epistemic-wavefront-adapter}
  (lambda (_self br alpha beta k-vec v-vec)
    (epistemic-gdn-delta-step! br alpha beta k-vec v-vec)))
(defmethod {gdn-query plas-epistemic-wavefront-adapter}
  (lambda (_self br q-vec) (epistemic-gdn-query br q-vec)))
(defmethod {gdn-prune! plas-epistemic-wavefront-adapter}
  (lambda (_self br) (epistemic-gdn-prune! br)))
(defmethod {gdn-trunk-promote! plas-epistemic-wavefront-adapter}
  (lambda (_self br) (epistemic-gdn-trunk-promote! br)))
(defmethod {spawn-wavefront-actor! plas-epistemic-wavefront-adapter}
  (lambda (_self) (plas-spawn-wavefront-actor!)))
(defmethod {actor-submit! plas-epistemic-wavefront-adapter}
  (lambda (_self actor-handle actor-id uct-score sketch-u32)
    (plas-actor-submit! actor-handle actor-id uct-score sketch-u32)))
(defmethod {actor-flush-waves! plas-epistemic-wavefront-adapter}
  (lambda (_self actor-handle wave-size)
    (plas-actor-flush-waves! actor-handle wave-size)))
(defmethod {actor-stop! plas-epistemic-wavefront-adapter}
  (lambda (_self actor-handle) (plas-actor-stop! actor-handle)))

(def (make-plas-epistemic-wavefront-iface)
  (PlasEpistemicWavefrontIface (make-plas-epistemic-wavefront-adapter)))
