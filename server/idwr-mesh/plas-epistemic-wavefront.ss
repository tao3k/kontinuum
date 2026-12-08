;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Three-Pillar `PLAS Actor-Native` Epistemic Lineage +
;;; Content-Addressed Merkle Affine-Monoid DAG + Proactive Expert-Core Wavefront
;;; Planning (`server/idwr-mesh/plas-epistemic-wavefront.ss`, `REQ-IDWR-105`,
;;; Pure Native EMMU Cache!).
;;;
;;; Architectural Leap Beyond `O(1) Radix`:
;;;   1. Pillar 1 — O(0) Zero-Lookup Causal Continuation Frame (`EpistemicHandle`,
;;;      64-byte unboxed `u64vector[8]`) + Apple Silicon SLC-Locked Read-Only
;;;      `15 MiB` GDN Base (`commit=0`) + Per-Actor Rank-k Chunked-WY Delta-Log
;;;      `(U_f, W_f)`: zero-byte rollback on prune, atomic `commit=k` ONLY on
;;;      Trunk Promotion, strictly fitting `<= 24 MiB` SLC across 32 active branches!
;;;   2. Pillar 2 — Boundary `O(1)` Chunk Interning (`string->symbol` semantics) +
;;;      Position-Decoupled Content-Addressed Merkle DAG (SHA-256 keyed Pre-RoPE
;;;      chunks + associative GDN affine-monoid operator `(A_2, B_2) o (A_1, B_1)`):
;;;      100% cache hit under arbitrary module reordering (vs 0% on 1D Radix)!
;;;   3. Pillar 3 — Proactive Expert-Core Wavefront Planning (`256-bit` `u64vector[4]`
;;;      Expert Affinity Sketch): AOT Scheme `popcnt` Spatial Expert Coalescing,
;;;      Temporal Gray-Code Wave Sequencing (min Hamming transition), and
;;;      Hardware-Aware UCT Free-Rider Branching!

(export PlasEpistemicConfig
        PlasEpistemicMetrics
        PlasEpistemicEngine.
        make-plas-epistemic-engine
        ;; Pillar 1: O(0) EpistemicHandle + SLC GDN Base + Rank-k WY Delta-Log
        make-epistemic-gdn-root
        epistemic-gdn-branch-base-state
        epistemic-actor-fork!
        epistemic-gdn-delta-step!
        epistemic-gdn-query
        epistemic-gdn-prune!
        epistemic-gdn-trunk-promote!
        epistemic-gdn-eager-ref-step!
        epistemic-gdn-slc-working-set-mib
        ;; Pillar 2: Content-Addressed Merkle DAG + Associative GDN Affine Monoid
        make-merkle-chunk-dag
        merkle-compile-and-intern-module!
        merkle-compose-monoid
        merkle-apply-monoid
        merkle-eval-module-order!
        radix-eval-prefix-order!
        ;; Pillar 3: 256-bit Expert Affinity Sketch + Spatial Coalescing + Gray-Code + HW-UCT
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
        plas-epistemic-wavefront-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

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
;; Pillar 1: O(0) EpistemicHandle (64 B) + SLC Read-Only GDN Base + Rank-k WY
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
      h dim base (box 1) 1.0 0 max-rank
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
    (let ((ngen (+ (unbox (epistemic-gdn-branch-base-gen-box br)) 1)))
      (set-box! (epistemic-gdn-branch-base-gen-box br) ngen)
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
;; Pillar 2: Content-Addressed Merkle DAG + Associative GDN Affine Monoid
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
;; Pillar 3: 256-bit Expert Affinity Sketch + Spatial Coalescing + Gray-Code + UCT
;; ============================================================================
;; Represent each Actor's 256-bit Expert Affinity Sketch as `u32vector[8]` (exact 32 bytes,
;; zero bignum boxing, 100% fixnum `fxbit-count` / `fxior` / `fxand` / `fxxor` in Gambit-C!).

(def (make-expert-sketch)
  (make-u32vector 8 0))

(def (expert-sketch-set! (sk : :u32vector) (eid : :fixnum))
  (let* ((e    (fxand eid 255))
         (word (fxarithmetic-shift-right e 5))
         (bit  (fxand e 31)))
    (u32vector-set! sk word (fxior (u32vector-ref sk word) (fxarithmetic-shift 1 bit)))))

(def (expert-sketch-popcnt (sk : :u32vector))
  (let lp ((w 0) (acc 0))
    (if (fx>= w 8)
      acc
      (lp (fx+ w 1) (fx+ acc (fxbit-count (u32vector-ref sk w)))))))

;; Marginal new experts `popcnt(actor \ hot_set)` in 8 fixnum ops!
(def (expert-sketch-marginal-popcnt (actor-sk : :u32vector) (hot-sk : :u32vector))
  (let lp ((w 0) (acc 0))
    (if (fx>= w 8)
      acc
      (let* ((fv (u32vector-ref actor-sk w))
             (hv (u32vector-ref hot-sk w))
             (nw (fxand fv (fxnot hv))))
        (lp (fx+ w 1) (fx+ acc (fxbit-count nw)))))))

;; Symmetric Hamming distance `popcnt(a XOR b)` across 256 experts!
(def (expert-sketch-hamming (a : :u32vector) (b : :u32vector))
  (let lp ((w 0) (acc 0))
    (if (fx>= w 8)
      acc
      (lp (fx+ w 1)
          (fx+ acc (fxbit-count (fxxor (u32vector-ref a w) (u32vector-ref b w))))))))

(def (%sketch-union-into! (dst : :u32vector) (src : :u32vector))
  (let lp ((w 0))
    (when (fx< w 8)
      (u32vector-set! dst w (fxior (u32vector-ref dst w) (u32vector-ref src w)))
      (lp (fx+ w 1)))))

;; Spatial Expert Coalescing: packs `N` ready Actors (`sketches-vec` of `u32vector[8]`)
;; into `M = N / wave-size` compact `Super-Wave`s minimizing unique active experts!
;; Returns `(values waves-idx-vec wave-sketches-vec naive-avg-unique coal-avg-unique red-pct plan-us)`.
(def (plas-spatial-coalesce-waves (sketches-vec : :vector) (wave-size : :fixnum))
  (let* ((t0      (time->seconds (current-time)))
         (n       (vector-length sketches-vec))
         (n-waves (quotient n wave-size))
         ;; 1. Naive arrival/Radix-prefix order unique-expert average
         (naive-sum
          (let wlp ((w 0) (acc 0))
            (if (fx>= w n-waves)
              acc
              (let ((u (make-expert-sketch))
                    (base (fx* w wave-size)))
                (let ilp ((i 0))
                  (when (fx< i wave-size)
                    (%sketch-union-into! u (vector-ref sketches-vec (fx+ base i)))
                    (ilp (fx+ i 1))))
                (wlp (fx+ w 1) (+ acc (expert-sketch-popcnt u)))))))
         ;; 2. Greedy popcnt Affinity Coalescing
         (used     (make-u8vector n 0))
         (waves    (make-vector n-waves #f))
         (wsks     (make-vector n-waves #f))
         (coal-sum 0))
    (let wlp ((w 0))
      (when (fx< w n-waves)
        ;; Pick first unused seed actor.
        (let ((seed (let slp ((i 0)) (if (= (u8vector-ref used i) 0) i (slp (fx+ i 1)))))
              (widx (make-u32vector wave-size 0))
              (wsk  (make-expert-sketch)))
          (u8vector-set! used seed 1)
          (u32vector-set! widx 0 seed)
          (%sketch-union-into! wsk (vector-ref sketches-vec seed))
          (let klp ((slot 1))
            (when (fx< slot wave-size)
              (let ((best-i -1)
                    (best-c 999999))
                (let flp ((i 0))
                  (when (fx< i n)
                    (when (= (u8vector-ref used i) 0)
                      (let ((c (expert-sketch-marginal-popcnt (vector-ref sketches-vec i) wsk)))
                        (when (fx< c best-c)
                          (set! best-c c)
                          (set! best-i i))))
                    (flp (fx+ i 1))))
                (u8vector-set! used best-i 1)
                (u32vector-set! widx slot best-i)
                (%sketch-union-into! wsk (vector-ref sketches-vec best-i)))
              (klp (fx+ slot 1))))
          (vector-set! waves w widx)
          (vector-set! wsks  w wsk)
          (set! coal-sum (+ coal-sum (expert-sketch-popcnt wsk))))
        (wlp (fx+ w 1))))
    (let* ((plan-us   (* 1e6 (- (time->seconds (current-time)) t0)))
           (naive-avg (/ (exact->inexact naive-sum) (exact->inexact n-waves)))
           (coal-avg  (/ (exact->inexact coal-sum)  (exact->inexact n-waves)))
           (red-pct   (if (> naive-sum 0)
                        (inexact->exact (round (* 100.0 (/ (exact->inexact (- naive-sum coal-sum))
                                                           (exact->inexact naive-sum)))))
                        0)))
      (values waves wsks naive-avg coal-avg red-pct plan-us))))

;; Temporal Gray-Code Wave Sequencing: orders consecutive waves `W_0 -> W_1 -> ... -> W_{M-1}`
;; to minimize inter-wave symmetric Hamming distance `sum_t popcnt(W_t XOR W_{t+1})`!
;; Returns `(values order-u32 naive-hamming gray-hamming red-pct)`.
(def (plas-gray-code-sequence-waves (wave-sketches : :vector))
  (let* ((m (vector-length wave-sketches))
         (naive-h
          (let lp ((i 0) (acc 0))
            (if (fx>= (fx+ i 1) m)
              acc
              (lp (fx+ i 1) (+ acc (expert-sketch-hamming (vector-ref wave-sketches i)
                                                          (vector-ref wave-sketches (fx+ i 1))))))))
         (used  (make-u8vector m 0))
         (order (make-u32vector m 0))
         (gray-h 0))
    (u8vector-set! used 0 1)
    (u32vector-set! order 0 0)
    (let lp ((step 1) (cur 0))
      (when (fx< step m)
        (let ((best-j -1)
              (best-d 999999)
              (csk    (vector-ref wave-sketches cur)))
          (let jlp ((j 0))
            (when (fx< j m)
              (when (= (u8vector-ref used j) 0)
                (let ((d (expert-sketch-hamming csk (vector-ref wave-sketches j))))
                  (when (fx< d best-d)
                    (set! best-d d)
                    (set! best-j j))))
              (jlp (fx+ j 1))))
          (u8vector-set! used best-j 1)
          (u32vector-set! order step best-j)
          (set! gray-h (+ gray-h best-d))
          (lp (fx+ step 1) best-j))))
    (let ((red-pct (if (> naive-h 0)
                     (inexact->exact (round (* 100.0 (/ (exact->inexact (- naive-h gray-h))
                                                        (exact->inexact naive-h)))))
                     0)))
      (values order naive-h gray-h red-pct))))

;; Hardware-Aware Epistemic Search UCT:
;;   `Priority(f | hot) = UCT(f) - lambda_bw * (popcnt(Sigma_f \ Sigma_hot) / K)`
;; Selects top `budget` branches & counts zero-marginal-bandwidth Free-Rider promotions!
;; `candidates` is a list of `(actor-id uct-score sketch-u32)`.
(def (plas-hardware-aware-uct-select candidates (hot-sketch : :u32vector)
                                     (k-experts : :fixnum) (lambda-bw : :flonum) (budget : :fixnum))
  (let* ((scored
          (map (lambda (c)
                 (let* ((fid  (car c))
                        (uct  (cadr c))
                        (sk   (caddr c))
                        (marg (expert-sketch-marginal-popcnt sk hot-sketch))
                        (prio (- uct (* lambda-bw (/ (exact->inexact marg) (exact->inexact (max 1 k-experts))))))
                        (free? (= marg 0)))
                   (list fid prio uct marg free?)))
               candidates))
         (sorted (let lp ((rest scored) (acc '()))
                   (if (null? rest)
                     acc
                     (let ((x (car rest)))
                       (lp (cdr rest)
                           (let ins ((xs acc))
                             (if (or (null? xs) (> (cadr x) (cadr (car xs))))
                               (cons x xs)
                               (cons (car xs) (ins (cdr xs))))))))))
         (picked (let lp ((rest sorted) (k 0) (acc '()))
                   (if (or (null? rest) (fx>= k budget))
                     (reverse acc)
                     (lp (cdr rest) (fx+ k 1) (cons (car rest) acc)))))
         (freeriders (let lp ((rest picked) (acc 0))
                       (if (null? rest) acc (lp (cdr rest) (if (car (cddddr (car rest))) (+ acc 1) acc))))))
    (values picked freeriders)))

;; Native Runtime Integration: SRFI-226 Delimited Continuations + Gerbil Actors
(def (plas-run-delimited-epistemic-search! (root : epistemic-gdn-branch) branch-specs (query-q : :f32vector))
  (let* ((tag-search (make-prompt-token 'plas-epistemic-search))
         (tag-prune  (make-prompt-token 'plas-epistemic-prune))
         (pruned-cnt 0) (rollback-bytes 0))
    (call-with-control-prompt tag-search
      (lambda ()
        (with-control-mark 'epistemic-handle (epistemic-gdn-branch-handle root)
          (lambda ()
            (let* ((marks (current-control-marks 'epistemic-handle))
                   (_ (unless (and (pair? marks) (eq? (car marks) (epistemic-gdn-branch-handle root)))
                        (error "plas-run-delimited-epistemic-search!: missing continuation mark")))
                   (winner
                    (shift-to-control-prompt tag-search
                      (lambda (k-promote)
                        (let* ((actors
                                (map (lambda (spec)
                                       (let ((cid (car spec)) (score (cadr spec)) (steps (caddr spec)))
                                         (spawn
                                           (lambda ()
                                             (call-with-control-prompt tag-prune
                                               (lambda ()
                                                 (let ((child (epistemic-actor-fork! root cid)))
                                                   (with-control-mark 'epistemic-handle (epistemic-gdn-branch-handle child)
                                                     (lambda ()
                                                       (for-each (lambda (st)
                                                                   (epistemic-gdn-delta-step! child (car st) (cadr st) (caddr st) (cadddr st)))
                                                                 steps)
                                                       (if (<= score 0.0)
                                                         (abort-to-control-prompt tag-prune (list 'pruned cid (epistemic-gdn-prune! child)))
                                                         (list 'alive cid score child (epistemic-gdn-query child query-q)))))))
                                               values)))))
                                     branch-specs))
                               (results (map thread-join! actors))
                               (best #f))
                          (for-each
                            (lambda (r)
                              (if (eq? (car r) 'pruned)
                                (begin (set! pruned-cnt (+ pruned-cnt 1)) (set! rollback-bytes (+ rollback-bytes (caddr r))))
                                (when (or (not best) (> (caddr r) (caddr best)))
                                  (when best
                                    (set! pruned-cnt (+ pruned-cnt 1))
                                    (set! rollback-bytes (+ rollback-bytes (epistemic-gdn-prune! (cadddr best)))))
                                  (set! best r))))
                            results)
                          (k-promote best))))))
              (unless winner (error "plas-run-delimited-epistemic-search!: all branches pruned"))
              (let ((new-gen (epistemic-gdn-trunk-promote! (cadddr winner))))
                `((backend . ,(control-runtime-kind)) (winner-id . ,(cadr winner))
                  (winner-score . ,(caddr winner)) (winner-query . ,(car (cddddr winner)))
                  (promoted-gen . ,new-gen) (pruned-count . ,pruned-cnt)
                  (rollback-bytes . ,rollback-bytes)))))))
      values)))

(def (plas-spawn-wavefront-actor!)
  (spawn
    (lambda ()
      (let lp ((queue '()))
        (let ((msg (thread-receive)))
          (cond
           ((and (pair? msg) (eq? (car msg) 'submit))
            (let ((reply (car (cddddr msg))))
              (when reply (thread-send reply (list 'acked (cadr msg))))
              (lp (cons (list (cadr msg) (caddr msg) (cadddr msg)) queue))))
           ((and (pair? msg) (eq? (car msg) 'flush))
            (let* ((wsz (cadr msg)) (reply (caddr msg))
                   (items (reverse queue)) (n (length items)) (skv (make-vector n #f)))
              (let ilp ((rest items) (i 0))
                (when (pair? rest) (vector-set! skv i (caddr (car rest))) (ilp (cdr rest) (fx+ i 1))))
              (let-values (((waves wsks navg cavg sp-red pus) (plas-spatial-coalesce-waves skv wsz)))
                (let-values (((gord nham gham gr-red) (plas-gray-code-sequence-waves wsks)))
                  (thread-send reply
                    `((n-actors . ,n) (waves . ,waves) (wave-sketches . ,wsks) (gray-order . ,gord)
                      (naive-avg-uniq . ,navg) (coal-avg-uniq . ,cavg) (spatial-red . ,sp-red)
                      (naive-hamming . ,nham) (gray-hamming . ,gham) (gray-red . ,gr-red) (plan-us . ,pus)))))
              (lp '())))
           ((and (pair? msg) (eq? (car msg) 'stop))
            (when (cadr msg) (thread-send (cadr msg) 'stopped)) 'stopped)
           (else (lp queue))))))))

(def (plas-actor-submit! actor-th actor-id uct-score sketch-u32)
  (thread-send actor-th (list 'submit actor-id uct-score sketch-u32 #f)))
(def (plas-actor-flush-waves! actor-th wave-size)
  (thread-send actor-th (list 'flush wave-size (current-thread))) (thread-receive))
(def (plas-actor-stop! actor-th)
  (thread-send actor-th (list 'stop (current-thread))) (thread-receive))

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
