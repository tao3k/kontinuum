;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Active-Subspace Sparse Q6_K LM-Head & Union-Coalesced Branch Wavefront
;;; (`runtime/residency/subspace-vocab-wavefront.ss`, ADR-0121 / REQ-SUBW-1..3).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   1. `narrow-active-vocab-subspace`: intersects syntax/DFA candidates, AST scope
;;;      candidates, deny-list ACL exclusions, and inline relational predicates BEFORE
;;;      invoking any `Q6_K` matrix multiply (`422` on empty subspace, `0` rows loaded!).
;;;   2. `coalesce-wavefront-subspaces`: coalesces `W in [1, 16]` concurrent branches'
;;;      legal subspaces into one ascending deduplicated union `U` (`|U| <= sum_b |C_b|`,
;;;      `|U| <= V`) with per-branch offset maps so `Q6_K` weights load ONCE per wavefront.
;;;   3. `execute-policy-sealed-subspace-lmhead!` & `execute-union-coalesced-wavefront-lmhead!`:
;;;      exact 64-bit `(domain_tag, policy_seal)` isolation (immune to `u32` collision `403`),
;;;      REAL `ADR-0093` fused `RMSNorm -> Q8_0` + sparse `Q6_K` I8MM/SMMLA execution,
;;;      tenant-authenticated candidate-indexed sparse LoRA overlay (`peft-adapter-bundle`),
;;;      and canonical deterministic Top-K via `vocab-topk-better?` (`1W == NW` `0-ULP`).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/csrc/ffi-platform
                 simd-q8-prepack-bytes)
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 apply-composed-sparse-vocab-deltas-batch-f32!))

(export +q6k-superblock-bytes+
        +max-wavefront-width+
        q6k-vocab-row-bytes
        compute-subspace-bandwidth-savings
        narrow-active-vocab-subspace
        coalesce-wavefront-subspaces
        extract-canonical-topk-from-scores
        execute-policy-sealed-subspace-lmhead!
        execute-union-coalesced-wavefront-lmhead!)

(def +q6k-superblock-bytes+ 210)
(def +max-wavefront-width+  16)

(def (%u32-low (n : :integer)) => :integer
  (bitwise-and n #xFFFFFFFF))

(def (%valid-dom-seal? dtag pseal) => :boolean
  (and (integer? dtag) (> dtag 0)
       (string? pseal) (> (string-length pseal) 0)))

(def (q6k-vocab-row-bytes (hidden-dim : :fixnum)) => :integer
  (* (quotient hidden-dim 256) +q6k-superblock-bytes+))

(def (compute-subspace-bandwidth-savings (vocab-size : :fixnum)
                                         (cand-count : :fixnum)
                                         (hidden-dim : :fixnum))
  (let* ((rb    (q6k-vocab-row-bytes hidden-dim))
         (dense (* vocab-size rb))
         (sp    (* cand-count rb))
         (saved (max 0 (- dense sp)))
         (bps   (if (> dense 0) (quotient (* saved 10000) dense) 0))
         (milli (if (> sp 0) (quotient (* dense 1000) sp) 0)))
    (hash ("vocab_size"           vocab-size)
          ("cand_count"           cand-count)
          ("hidden_dim"           hidden-dim)
          ("row_bytes_q6k"        rb)
          ("dense_weight_bytes"   dense)
          ("sparse_weight_bytes"  sp)
          ("saved_weight_bytes"   saved)
          ("saving_bps"           bps)
          ("weight_reduction_milli" milli))))

(def (%validate-id-list (xs : :list) (vocab-size : :fixnum))
  (let lp ((rest xs))
    (cond ((null? rest) #t)
          ((not (and (fixnum? (car rest)) (fx>= (car rest) 0) (fx< (car rest) vocab-size))) #f)
          (else (lp (cdr rest))))))

(def (%sort-dedup-fixnums (xs : :list))
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (let lp ((i 1))
      (when (fx< i n)
        (let ((cur (vector-ref v i)))
          (let sh ((j (fx- i 1)))
            (if (and (fx>= j 0) (fx> (vector-ref v j) cur))
              (begin (vector-set! v (fx+ j 1) (vector-ref v j)) (sh (fx- j 1)))
              (vector-set! v (fx+ j 1) cur))))
        (lp (fx+ i 1))))
    (let dlp ((i 0) (prev -1) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (let ((cur (vector-ref v i)))
          (if (fx= cur prev)
            (dlp (fx+ i 1) prev acc)
            (dlp (fx+ i 1) cur (cons cur acc))))))))

(def (%list->u32vector (xs : :list))
  (let* ((n (length xs))
         (u (make-u32vector n 0)))
    (let lp ((i 0) (rest xs))
      (when (pair? rest)
        (u32vector-set! u i (car rest))
        (lp (fx+ i 1) (cdr rest))))
    u))

(def (%list->id-set (xs : :list))
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (x) (hash-put! ht x #t)) xs)
    ht))

;; Pre-GEMV multi-plane active-subspace intersection (`REQ-SUBW-1`).
;; Intersects `syntax-ids` with optional `scope-ids`, removes `deny-ids`, and applies
;; optional relational predicate `pred-fn` `(id -> boolean)` BEFORE loading any `Q6_K` row.
;; Returns `(values ok? code cands-u32-or-err report-hash)`.
;; Empty intersection fails closed with `422 'empty-active-subspace` (`rows_loaded = 0`).
(def (narrow-active-vocab-subspace (vocab-size : :fixnum)
                                   (syntax-ids : :list)
                                   scope-ids: (scope-ids #f)
                                   deny-ids: (deny-ids '())
                                   pred-fn: (pred-fn #f))
  (cond
   ((or (fx<= vocab-size 0)
        (not (list? syntax-ids))
        (and scope-ids (not (list? scope-ids)))
        (not (list? deny-ids))
        (and pred-fn (not (procedure? pred-fn))))
    (values #f 400 (hash ("error" "invalid-subspace-arguments") ("rows_loaded" 0)) #f))
   ((or (not (%validate-id-list syntax-ids vocab-size))
        (and scope-ids (not (%validate-id-list scope-ids vocab-size)))
        (not (%validate-id-list deny-ids vocab-size)))
    (values #f 400 (hash ("error" "token-id-out-of-vocab-range") ("rows_loaded" 0)) #f))
   (else
    (let* ((syn-sorted (%sort-dedup-fixnums syntax-ids))
           (scp-ht     (and scope-ids (%list->id-set scope-ids)))
           (den-ht     (%list->id-set deny-ids))
           (den-drop   0)
           (scp-drop   0)
           (pred-drop  0)
           (kept-rev   '()))
      (for-each
        (lambda (tid)
          (cond
           ((and scp-ht (not (hash-key? scp-ht tid)))
            (set! scp-drop (fx+ scp-drop 1)))
           ((hash-key? den-ht tid)
            (set! den-drop (fx+ den-drop 1)))
           ((and pred-fn (not (with-catch (lambda (_) #f) (lambda () (and (pred-fn tid) #t)))))
            (set! pred-drop (fx+ pred-drop 1)))
           (else
            (set! kept-rev (cons tid kept-rev)))))
        syn-sorted)
      (let* ((kept (reverse kept-rev))
             (cnt  (length kept))
             (rep  (hash ("vocab_size"      vocab-size)
                         ("syntax_unique"   (length syn-sorted))
                         ("scope_dropped"   scp-drop)
                         ("deny_dropped"    den-drop)
                         ("pred_dropped"    pred-drop)
                         ("active_count"    cnt)
                         ("active_ids"      kept))))
        (if (fx= cnt 0)
          (begin
            (hash-put! rep "error" "empty-active-subspace")
            (hash-put! rep "rows_loaded" 0)
            (values #f 422 rep rep))
          (values #t 200 (%list->u32vector kept) rep)))))))

;; Coalesce `W in [1, 16]` concurrent branches' legal subsets into ONE deduplicated ascending
;; union `u32vector` `U` (`|U| <= sum_b |C_b|` and `|U| <= V`) plus per-branch offset vectors.
;; Returns `(values ok? code union-u32 branch-offset-vecs stats-hash)`.
(def (coalesce-wavefront-subspaces (vocab-size : :fixnum) (branch-cand-lists : :list))
  (let ((W (if (list? branch-cand-lists) (length branch-cand-lists) 0)))
    (cond
     ((or (fx<= vocab-size 0) (fx< W 1) (fx> W +max-wavefront-width+))
      (values #f 400 (hash ("error" "invalid-wavefront-width-or-vocab")) #f #f))
     (else
      (let ((norm-rev '()) (all-ids '()) (sum-sz 0) (err-code 0) (err-idx -1))
        (let blp ((i 0) (rest branch-cand-lists))
          (when (and (pair? rest) (fx= err-code 0))
            (let ((bs (car rest)))
              (cond
               ((or (not (list? bs)) (not (%validate-id-list bs vocab-size)))
                (set! err-code 400) (set! err-idx i))
               (else
                (let ((sd (%sort-dedup-fixnums bs)))
                  (if (null? sd)
                    (begin (set! err-code 422) (set! err-idx i))
                    (begin
                      (set! sum-sz (fx+ sum-sz (length sd)))
                      (set! norm-rev (cons sd norm-rev))
                      (set! all-ids (append sd all-ids))
                      (blp (fx+ i 1) (cdr rest))))))))))
        (cond
         ((fx= err-code 400)
          (values #f 400 (hash ("error" "invalid-branch-candidate-ids") ("branch_index" err-idx)) #f #f))
         ((fx= err-code 422)
          (values #f 422 (hash ("error" "empty-branch-subspace") ("branch_index" err-idx)) #f #f))
         (else
          (let* ((u-list  (%sort-dedup-fixnums all-ids))
                 (u-vec   (%list->u32vector u-list))
                 (u-len   (u32vector-length u-vec))
                 (pos-ht  (make-hash-table-eq))
                 (norm    (reverse norm-rev))
                 (offs-v  (make-vector W #f)))
            (let plp ((i 0) (rs u-list))
              (when (pair? rs)
                (hash-put! pos-ht (car rs) i)
                (plp (fx+ i 1) (cdr rs))))
            (let blp ((b 0) (rs norm))
              (when (pair? rs)
                (let* ((bl (car rs))
                       (ov (make-u32vector (length bl) 0)))
                  (let ilp ((j 0) (xs bl))
                    (when (pair? xs)
                      (u32vector-set! ov j (hash-get pos-ht (car xs)))
                      (ilp (fx+ j 1) (cdr xs))))
                  (vector-set! offs-v b ov))
                (blp (fx+ b 1) (cdr rs))))
            (values #t 200 u-vec offs-v
                    (hash ("wave_width"       W)
                          ("sum_branch_cands" sum-sz)
                          ("union_count"      u-len)
                          ("shared_rows_saved" (fx- sum-sz u-len))
                          ("union_ids"        u-list)))))))))))

;; Deterministic canonical Top-K extraction matching `vocab-topk-better?`
;; (higher score wins; exact tie prefers strictly smaller `token_id`).
;; Returns list of `(token-id . score)` pairs of length `min(count, k-top)`.
(def (extract-canonical-topk-from-scores (cand-ids : :u32vector)
                                         (scores : :f32vector)
                                         (row-off : :fixnum)
                                         (count : :fixnum)
                                         (k-top : :fixnum))
  (let ((k (fxmin count (fxmax 1 k-top))))
    (let ilp ((i 0) (best '()))
      (if (fx>= i count)
        best
        (let ((tid (u32vector-ref cand-ids i))
              (sc  (f32vector-ref scores (fx+ row-off i))))
          (let ins ((xs best) (idx 0))
            (cond
             ((fx>= idx k) (ilp (fx+ i 1) best))
             ((null? xs)
              (ilp (fx+ i 1) (append best (list (cons tid sc)))))
             ((vocab-topk-better? sc tid (cdr (car xs)) (car (car xs)))
              (let ((merged (let m ((ys best) (j 0) (acc '()))
                              (cond ((fx>= j k) (reverse acc))
                                    ((fx= j idx) (m ys (fx+ j 1) (cons (cons tid sc) acc)))
                                    ((null? ys) (reverse acc))
                                    (else (m (cdr ys) (fx+ j 1) (cons (car ys) acc)))))))
                (ilp (fx+ i 1) merged)))
             (else (ins (cdr xs) (fx+ idx 1))))))))))

(def (%compute-rmsnorm-f32 (x : :f32vector) (wn : :f32vector)
                           (B : :fixnum) (K : :fixnum) (eps : :flonum))
  (let ((out (make-f32vector (fx* B K) 0.0)))
    (let blp ((b 0))
      (when (fx< b B)
        (let* ((base (fx* b K))
               (ss   (let slp ((i 0) (acc 0.0))
                       (if (fx>= i K) acc
                         (let ((v (f32vector-ref x (fx+ base i))))
                           (slp (fx+ i 1) (fl+ acc (fl* v v)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact K)) eps)))))
          (let ilp ((i 0))
            (when (fx< i K)
              (f32vector-set! out (fx+ base i)
                              (fl* (fl* (f32vector-ref x (fx+ base i)) inv)
                                   (f32vector-ref wn i)))
              (ilp (fx+ i 1)))))
        (blp (fx+ b 1))))
    out))

(def (%validate-vocab-deltas (deltas : :list) expected-domain (H : :fixnum))
  (let ((eu (%u32-low expected-domain)))
    (let lp ((xs deltas))
      (if (null? xs)
        (values #t 200 #f)
        (let* ((d  (car xs))
               (dt (.@ d domain-tag))
               (di (.@ d d-in)))
          (cond
           ((not (and (integer? dt) (> dt 0)))
            (values #f 400 (hash ("error" "invalid-vocab-delta-domain") ("rows_loaded" 0))))
           ((not (= dt expected-domain))
            (values #f 403 (hash ("error" "vocab-delta-tenant-mismatch")
                                 ("delta_id" (.@ d id))
                                 ("u32_domain_collided" (= (%u32-low dt) eu))
                                 ("rows_loaded" 0))))
           ((not (fx= di H))
            (values #f 400 (hash ("error" "vocab-delta-dim-mismatch")
                                 ("expected_d_in" H) ("actual_d_in" di) ("rows_loaded" 0))))
           (else (lp (cdr xs)))))))))

;; Policy-sealed active-subspace sparse `Q6_K` `LM-Head` + optional sparse LoRA (`REQ-SUBW-1..2`).
;; Returns `(values ok? code report-hash)`.
(def (execute-policy-sealed-subspace-lmhead!
       (B : :fixnum) (V : :fixnum) (H : :fixnum)
       (x-f32 : :f32vector) (wn-f32 : :f32vector) (eps : :flonum)
       (w-q6k-u8 : :u8vector)
       (syntax-ids : :list)
       (slab-pool : worker-slab-pool)
       req-domain req-policy-seal
       expected-domain expected-policy-seal
       scope-ids: (scope-ids #f)
       deny-ids: (deny-ids '())
       pred-fn: (pred-fn #f)
       deltas: (deltas '())
       x-norm-in: (xnorm-in #f)
       k-top: (k-top 8)
       softcap: (softcap 0.0)
       desired-workers: (desired-w 0)
       override-mode: (ov-mode -1)
       commit?: (commit? #t))
  (cond
   ((or (not (%valid-dom-seal? req-domain req-policy-seal))
        (not (%valid-dom-seal? expected-domain expected-policy-seal)))
    (values #f 400 (hash ("error" "invalid-domain-or-policy-seal") ("rows_loaded" 0))))
   ((or (not (= req-domain expected-domain))
        (not (string=? req-policy-seal expected-policy-seal)))
    (values #f 403 (hash ("error" "subspace-lmhead-policy-or-tenant-mismatch")
                         ("u32_domain_collided"
                          (and (not (= req-domain expected-domain))
                               (= (%u32-low req-domain) (%u32-low expected-domain))))
                         ("rows_loaded" 0))))
   ((or (fx<= B 0) (fx<= V 0) (fx< H 256) (not (fx= (fxand H 255) 0))
        (fx< k-top 1) (fx> k-top +vocab-topk-max+)
        (fx< (f32vector-length x-f32) (fx* B H))
        (fx< (f32vector-length wn-f32) H)
        (< (u8vector-length w-q6k-u8) (* V (q6k-vocab-row-bytes H))))
    (values #f 400 (hash ("error" "invalid-lmhead-dimensions") ("rows_loaded" 0))))
   (else
    (let-values (((dok dcode drep) (%validate-vocab-deltas deltas expected-domain H)))
      (if (not dok)
        (values #f dcode drep)
        (let-values (((nok ncode cands nrep)
                      (narrow-active-vocab-subspace
                        V syntax-ids scope-ids: scope-ids deny-ids: deny-ids pred-fn: pred-fn)))
          (if (not nok)
            (values #f ncode cands)
            (let* ((C   (u32vector-length cands))
                   (bw  (compute-subspace-bandwidth-savings V C H))
                   (eff-k (fxmin k-top C)))
              (if (not commit?)
                (values #t 200 (hash ("status"      'readonly-aborted)
                                     ("cand_ids"    cands)
                                     ("cand_count"  C)
                                     ("rows_loaded" 0)
                                     ("out_mutated" #f)
                                     ("narrow"      nrep)
                                     ("bandwidth"   bw)))
                (let* ((plan   (compile-vocab-wave-plan B V H (fxmin k-top V) C softcap desired-w))
                       (pre-n  (:- (simd-q8-prepack-bytes B H) :fixnum))
                       (pre-u8 (make-u8vector pre-n 0))
                       (out    (make-f32vector (fx* B C) 0.0)))
                  (execute-rmsnorm-to-q8-smp! x-f32 wn-f32 B H eps pre-u8 slab-pool
                                              (vocab-wave-plan-workers plan))
                  (let ((slices (execute-vocab-sparse-rows-smp!
                                  plan pre-u8 w-q6k-u8 cands out slab-pool ov-mode)))
                    (when (pair? deltas)
                      (let ((xn (or xnorm-in (%compute-rmsnorm-f32 x-f32 wn-f32 B H eps))))
                        (apply-composed-sparse-vocab-deltas-batch-f32! deltas xn cands C out B)))
                    (let ((topks (make-vector B '())))
                      (let blp ((b 0))
                        (when (fx< b B)
                          (vector-set! topks b
                                       (extract-canonical-topk-from-scores
                                         cands out (fx* b C) C eff-k))
                          (blp (fx+ b 1))))
                      (values #t 200 (hash ("status"        'executed)
                                           ("domain_tag"    expected-domain)
                                           ("policy_seal"   expected-policy-seal)
                                           ("batch"         B)
                                           ("cand_ids"      cands)
                                           ("cand_count"    C)
                                           ("rows_loaded"   C)
                                           ("slices"        slices)
                                           ("lora_applied"  (pair? deltas))
                                           ("scores_f32"    out)
                                           ("topk_per_row"  topks)
                                           ("out_mutated"   #t)
                                           ("narrow"        nrep)
                                           ("bandwidth"     bw)))))))))))))))

;; Union-coalesced width-`W` multi-branch sparse `Q6_K` wavefront (`REQ-SUBW-3`).
;; Loads union `U = union_b C_b` ONCE across all `W` branches, then restricts each
;; branch's Top-K strictly to its own legal subspace `C_b`.
(def (execute-union-coalesced-wavefront-lmhead!
       (V : :fixnum) (H : :fixnum)
       (x-f32 : :f32vector) (wn-f32 : :f32vector) (eps : :flonum)
       (w-q6k-u8 : :u8vector)
       (branch-cand-lists : :list)
       (slab-pool : worker-slab-pool)
       req-domain req-policy-seal
       expected-domain expected-policy-seal
       deltas: (deltas '())
       k-top: (k-top 4)
       softcap: (softcap 0.0)
       desired-workers: (desired-w 0)
       override-mode: (ov-mode -1))
  (let-values (((cok ccode u-vec offs-v cstats)
                (coalesce-wavefront-subspaces V branch-cand-lists)))
    (if (not cok)
      (values #f ccode u-vec)
      (let* ((W      (length branch-cand-lists))
             (u-list (hash-get cstats "union_ids"))
             (u-len  (u32vector-length u-vec)))
        (let-values (((eok ecode erep)
                      (execute-policy-sealed-subspace-lmhead!
                        W V H x-f32 wn-f32 eps w-q6k-u8 u-list slab-pool
                        req-domain req-policy-seal expected-domain expected-policy-seal
                        deltas: deltas k-top: (fxmin k-top u-len)
                        softcap: softcap desired-workers: desired-w override-mode: ov-mode)))
          (if (not eok)
            (values #f ecode erep)
            (let ((scores (hash-get erep "scores_f32"))
                  (b-topks (make-vector W '())))
              ;; Scatter strictly each branch's own legal subset `C_b` from union scores!
              (let blp ((b 0))
                (when (fx< b W)
                  (let* ((ov   (vector-ref offs-v b))
                         (blen (u32vector-length ov))
                         (bcid (make-u32vector blen 0))
                         (bsc  (make-f32vector blen 0.0))
                         (base (fx* b u-len)))
                    (let jlp ((j 0))
                      (when (fx< j blen)
                        (let ((uidx (u32vector-ref ov j)))
                          (u32vector-set! bcid j (u32vector-ref u-vec uidx))
                          (f32vector-set! bsc j (f32vector-ref scores (fx+ base uidx))))
                        (jlp (fx+ j 1))))
                    (vector-set! b-topks b
                                 (extract-canonical-topk-from-scores bcid bsc 0 blen k-top)))
                  (blp (fx+ b 1))))
              (values #t 200 (hash ("status"              'executed)
                                   ("wave_width"          W)
                                   ("union_ids"           u-vec)
                                   ("union_count"         u-len)
                                   ("rows_loaded"         u-len)
                                   ("sum_branch_cands"    (hash-get cstats "sum_branch_cands"))
                                   ("shared_rows_saved"   (hash-get cstats "shared_rows_saved"))
                                   ("branch_topk"         b-topks)
                                   ("bandwidth"           (hash-get erep "bandwidth")))))))))))
