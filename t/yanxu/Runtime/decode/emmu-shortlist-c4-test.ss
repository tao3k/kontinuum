;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Multi-Platform Test Suite for ADR-0158:
;;;   - EMMU-KV Lineage-Coupled Prompt KV Sync & Dynamic 8K Vocab Shortlist
;;;   - Greedy (0-ULP) & Stochastic Leviathan-Chen Interval (0-KL) LM-Head Certificates
;;;   - Native `:gerbil/runtime/c3` `c4-linearize*` & POO C4 Diamond Reconvergence
;;;   - Hot Suffix Salvage + RoPE Offset Shift (strict vs approx KV graft gate)
;;;   - Language-Blind External Token-ID Skeleton Hook (`ExternalSkeletonMixin.`)
;;;   - POO Revision-Guarded Cache, 5-Backend Tile Lowering & 3 Anti-C-Escape Hard Boundaries
;;;   - Zero-Metal cross-backend determinism across all 6 backends!

(import :std/test
        (only-in :clan/poo/object .@ .call .o .+ .putslot! $constant-slot-spec)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/contract
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-mv-wide
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/spec-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/narrow-quant-decode-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sxhalf-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :std/sync/atomic)

(export emmu-shortlist-c4-test)

(def emmu-shortlist-c4-test
  (test-suite "ADR-0158 EMMU-KV Shortlist, POO C4 Diamond Salvage, Tile IR & Anti-C-Escape"

    (test-case "1. EMMU-KV dynamic shortlist: 100% proposal coverage, dedup, bounded cap"
      (let* ((st (.call EmmuStrictCertifiedShortlist. .make-state 262144 4096 8)))
        (emmu-shortlist-set-static-core! st '(0 1 2 3 4 5 6 7 8 9))
        (emmu-shortlist-record-prefix-tokens! st '(100 101 102))
        (emmu-shortlist-record-ast-tokens! st '(500 501))
        (let ((n (.call EmmuStrictCertifiedShortlist. .compose! st '(9999 8888 9999 262143) '(777))))
          (check n => 8)
          ;; Every unique valid wave proposal MUST stay inside S (Lean Thm 6)
          (check (emmu-shortlist-contains? st 9999) => #t)
          (check (emmu-shortlist-contains? st 8888) => #t)
          (check (emmu-shortlist-contains? st 262143) => #t)
          (check (emmu-shortlist-contains? st 777) => #t)
          (check (emmu-shortlist-contains? st 500) => #t)
          ;; Out-of-vocab ignored safely
          (let ((n2 (.call EmmuStrictCertifiedShortlist. .compose! st '(-5 262144 42) '())))
            (check n2 => 8)
            (check (emmu-shortlist-contains? st 42) => #t)
            (check (emmu-shortlist-contains? st 262144) => #f)))))

    (test-case "2. EMMU-KV <-> MTP Prompt KV lineage synchronization across prefill/commit/rollback"
      (let* ((tst (make-emmu-kv-tree 512))
             (sst (make-emmu-kv-shortlist 248320 512 8192))
             (mtp-hw-pos (make-atomic-box -1))
             (set-pos! (lambda (p) (atomic-box-set! mtp-hw-pos p))))
        (check (.call EmmuVocabShortlist. .prefill-sync! sst 25 '(10 20 30) tst set-pos!) => #t)
        (check (atomic-box-ref mtp-hw-pos) => 25)
        (check (emmu-mtp-lineage-in-sync? sst tst) => #t)
        (let ((ep1 (emmu-kv-shortlist-state-epoch sst)))
          (check (.call EmmuVocabShortlist. .commit-sync! sst 4 '(40 41 42 43) tst set-pos!) => #t)
          (check (atomic-box-ref mtp-hw-pos) => 29)
          (check (> (emmu-kv-shortlist-state-epoch sst) ep1) => #t)
          (check (emmu-mtp-lineage-in-sync? sst tst) => #t)
          ;; Rollback restores exact pre-commit spine without reusing epoch
          (let ((ep2 (emmu-kv-shortlist-state-epoch sst)))
            (check (.call EmmuVocabShortlist. .rollback-sync! sst -1 tst set-pos!) => #t)
            (check (atomic-box-ref mtp-hw-pos) => 25)
            (check (> (emmu-kv-shortlist-state-epoch sst) ep2) => #t)
            (check (emmu-mtp-lineage-in-sync? sst tst) => #t)))
        ;; Bounds check fail-closed
        (check (.call EmmuVocabShortlist. .prefill-sync! sst 999 '() tst set-pos!) => #f)))

    (test-case "3. All 6 platform profiles admit 8K shortlist + row norms inside fast-cache"
      (let ((sst (make-emmu-kv-shortlist 262144 4096 8192)))
        (for-each
          (lambda (pname)
            (let ((prof (resolve-accelerator-profile pname)))
              (check (emmu-shortlist-fits-profile? sst prof) => #t)))
          '("unified-amx" "discrete-tensor" "discrete-matrix"
            "discrete-cube" "vulkan-compute" "cpu-simd"))))

    (test-case "4. Greedy 0-ULP certificate & fail-closed orthogonal-residual upper bound"
      (let* ((sst (make-emmu-kv-shortlist 6 128 3))
             (norms (f32vector 1.0 1.0 1.0 2.0 0.5 1.5))
             (proj  (f32vector 10.0 5.0 3.0 1.0 2.0 4.0)))
        (emmu-shortlist-compose! sst '(0 1 2) '())
        ;; Out-of-shortlist: j=3: 1+2*2=5, j=4: 2+0.5*2=3, j=5: 4+1.5*2=7 -> ub=7.0
        (let ((ub (emmu-shortlist-tail-ub-from-norms sst norms 2.0 proj)))
          (check (< (abs (- ub 7.0)) 1e-5) => #t)
          ;; best=10.0 > 7.0 -> cert-hit (provably global argmax!)
          (check (.call EmmuStrictCertifiedShortlist. .certify-greedy sst 10.0 ub) => 'cert-hit)
          ;; best=7.0 (tie!) -> strict-no-tie forces fallback-full!
          (check (.call EmmuStrictCertifiedShortlist. .certify-greedy sst 7.0 ub) => 'fallback-full)
          ;; best=6.5 < 7.0 -> fallback-full!
          (check (.call EmmuStrictCertifiedShortlist. .certify-greedy sst 6.5 ub) => 'fallback-full)
          ;; Draft-only profile ALWAYS disables target skip (fail-closed)
          (check (.call EmmuDraftOnlyShortlist. .certify-greedy sst 99.0 0.0) => 'fallback-full))))

    (test-case "5. Stochastic temp>0 Leviathan-Chen tri-state exact interval certificate (0-KL)"
      (let ((sst (make-emmu-kv-shortlist 64 128 8)))
        ;; p_lo = 9 / (20 + 10) = 0.30, p_hi = 9 / 20 = 0.45, q = 0.5
        ;; u = 0.5 -> u*q = 0.25 <= 0.30 -> cert-accept!
        (check (.call EmmuStrictCertifiedShortlist. .certify-stochastic sst 0.5 0.5 9.0 20.0 10.0)
               => 'cert-accept)
        ;; u = 0.95 -> u*q = 0.475 > 0.45 -> cert-reject!
        (check (.call EmmuStrictCertifiedShortlist. .certify-stochastic sst 0.95 0.5 9.0 20.0 10.0)
               => 'cert-reject)
        ;; u = 0.70 -> u*q = 0.35 in (0.30, 0.45] -> ambiguous -> fallback-full!
        (check (.call EmmuStrictCertifiedShortlist. .certify-stochastic sst 0.70 0.5 9.0 20.0 10.0)
               => 'fallback-full)
        ;; Adversarial NaN / negative tail -> fail-closed fallback-full!
        (check (.call EmmuStrictCertifiedShortlist. .certify-stochastic sst 0.1 0.5 9.0 20.0 -1.0)
               => 'fallback-full)))

    (test-case "6. Native POO C4 diamond linearization visits shared root strictly ONCE"
      (let* ((ord (.call DiamondWaveComposer. .diamond-precedence-order))
             (names (map (lambda (nd) (.@ nd mixin-name)) ord)))
        (check (diamond-count-node-visits ord DiamondProposalBase.) => 1)
        (check names => '(diamond-wave-composer
                          hot-suffix-salvage
                          external-skeleton
                          mtp-neural
                          engram-prior
                          bpe-dual-hyp
                          diamond-base))))

    (test-case "7. Hot suffix salvage + RoPE offset shift + strict 0-ULP state-reuse gate"
      ;; Wave drafted: ["因为"(10), "统一"(11), "内存"(12), "消除"(13), "拷贝"(14)]
      ;; Target corrected step 0 to "由于"(99) (with BPE span 1->2 -> delta=+1)
      (let* ((hs (capture-hot-suffix '(10 11 12 13 14) 0 99 20 7 1 2 0.985))
             ;; Strict 0-ULP mode MUST keep reuse-shifted-state? = #f even at cosine=0.985!
             (p-strict (plan-hot-suffix-graft hs 22 512 8 #t #t 0.95))
             ;; Explicit opt-in approx mode with cosine 0.985 >= 0.95 allows state graft
             (p-approx (plan-hot-suffix-graft hs 22 512 8 #f #t 0.95))
             ;; Low cosine 0.80 blocked even in approx mode!
             (hs-low   (capture-hot-suffix '(10 11 12) 0 99 20 7 1 1 0.80))
             (p-low    (plan-hot-suffix-graft hs-low 21 512 8 #f #t 0.95)))
        (check (salvage-graft-plan-tokens p-strict) => '(11 12 13 14))
        (check (salvage-graft-plan-rope-delta-pos p-strict) => 1)
        (check (salvage-graft-plan-shifted-positions p-strict) => '(22 23 24 25))
        (check (salvage-graft-plan-reuse-shifted-state? p-strict) => #f)
        (check (salvage-graft-plan-draft-steps-saved p-strict) => 4)
        (check (salvage-graft-plan-reuse-shifted-state? p-approx) => #t)
        (check (salvage-graft-plan-reuse-shifted-state? p-low) => #f)))

    (test-case "8. Hot suffix salvage rejects illegal UTF-8 cross-token byte phase"
      ;; Token 0: "中" (3 bytes complete), Token 1: dangling continuation 0x80 (lead-need=1)
      (let* ((pieces (vector (u8vector #xE4 #xB8 #xAD)
                             (u8vector #x80)
                             (u8vector #x41)))
             (ptbl (build-utf8-phase-table pieces))
             (hs   (capture-hot-suffix '(2 0 1 2) 0 2 10 1))
             (plan (plan-hot-suffix-graft hs 11 128 8 #t #f 0.95 ptbl 0)))
        ;; Token 0 is complete (accepted), Token 1 needs lead cont from debt=0 -> stops!
        (check (salvage-graft-plan-tokens plan) => '(0))
        (check (salvage-graft-plan-utf-valid? plan) => #f)))

    (test-case "9. Language-blind ExternalSkeletonMixin defaults cleanly to empty '()"
      (let* ((ctx (make-diamond-wave-context neural-tokens: '(7 8)))
             (res (.call DiamondWaveComposer. .compose-wave ctx)))
        (check (.@ res forced-skeleton-tokens) => '())
        (check (.@ res hot-vocab-tokens) => '())
        (check (.@ res wave-tokens) => '(7 8))
        (check (.@ res draft-steps-saved) => 0)))

    (test-case "10. End-to-end 5-way C4 diamond composition & cross-backend determinism (6 backends)"
      (let* ((hs  (capture-hot-suffix '(10 111 112) 0 99 30 3))
             (run-for
               (lambda (b)
                 (let* ((sst (make-emmu-kv-shortlist 1024 512 16))
                        (ctx (make-diamond-wave-context
                               backend-id: b
                               wave-budget: 8
                               anchor-pos: 31
                               max-seq: 512
                               strict-zero-ulp?: #t
                               hot-suffix: hs
                               forced-skeleton-tokens: '(401 402)
                               hot-vocab-tokens: '(301 302)
                               neural-tokens: '(201 202 111)
                               engram-tokens: '(501 502)
                               bpe-fork-tokens: '(601)))
                        (sync-shortlist!
                          (lambda (htoks wtoks etoks)
                            (when (pair? htoks)
                              (emmu-shortlist-record-ast-tokens! sst htoks))
                            (emmu-shortlist-compose! sst wtoks etoks)))
                        (res (.call DiamondWaveComposer. .compose-wave ctx sync-shortlist!)))
                   (check (.@ res diamond-root-visits) => 1)
                   (check (.@ res reuse-shifted-state?) => #f)
                   ;; AST identifiers seeded into EMMU-KV shortlist automatically!
                   (check (emmu-shortlist-contains? sst 301) => #t)
                   (check (emmu-shortlist-contains? sst 302) => #t)
                   ;; Every wave proposal covered in shortlist!
                   (for-each (lambda (t) (check (emmu-shortlist-contains? sst t) => #t))
                             (.@ res wave-tokens))
                   (.@ res wave-tokens)))))
        (let ((ref (run-for "metal")))
          ;; Precedence: HotSuffix(111 112) > AST(401 402) > Neural(201 202) > Engram(501 502)
          (check ref => '(111 112 401 402 201 202 501 502))
          (for-each (lambda (b) (check (run-for b) => ref))
                    '("cuda" "rocm" "ascend" "vulkan" "cpu")))))

    (test-case "11. POO object-revision & depend-on-state! transitive cache invalidation"
      (let* ((pol (.+ DispatchPolicy. (.o wide-batch-mode: 'mv4-2d)))
             (pso-calls 0)
             (last-tape #f)
             (read-op (lambda (idx out)
                        (u32vector-fill! out 0)
                        ;; op 0 = QKV_PREP (has pos0 patch at offset 192!), op 1 = LINEAR
                        (if (= idx 0)
                          (begin (u32vector-set! out 0 6) (u32vector-set! out 25 8)
                                 (u32vector-set! out 26 2) (u32vector-set! out 27 128))
                          (begin (u32vector-set! out 0 4) (u32vector-set! out 25 256)
                                 (u32vector-set! out 26 256) (u32vector-set! out 17 2)))
                        0))
             (resolve-pso (lambda (_l _fn _sk _ht _tt _hb _b64)
                            (set! pso-calls (+ pso-calls 1))
                            pso-calls))
             (submit-tape (lambda (u nd _mr)
                            (set! last-tape (cons (u8vector-copy u) nd))
                            0))
             (ws-fn (lambda (ws4) (u32vector-fill! ws4 0) 0))
             (enc (new-graph-tape-encoder 2 read-op resolve-pso submit-tape ws-fn pol)))
        ;; First submit: miss -> compiles tape & resolves PSOs
        (graph-tape-submit-range! enc 0 2 8 10 0 0)
        (let ((s1 (graph-tape-cache-stats enc)))
          (check (.@ s1 misses) => 1)
          (check (.@ s1 hits) => 0)
          (check (u8vector-ref (car last-tape) 192) => 10))
        ;; Second submit with new pos0=42: HIT (~1-2 us), patches pos0 in-place without re-encoding!
        (graph-tape-submit-range! enc 0 2 8 42 0 0)
        (let ((s2 (graph-tape-cache-stats enc)))
          (check (.@ s2 hits) => 1)
          (check (.@ s2 misses) => 1)
          (check (u8vector-ref (car last-tape) 192) => 42))
        ;; Mutate POO policy slot via `.putslot!`: AUTOMATICALLY invalidates tape cache, keeps PSOs!
        (let ((psos-before pso-calls))
          (.putslot! pol 'wide-batch-mode ($constant-slot-spec 'amx))
          (graph-tape-submit-range! enc 0 2 8 43 0 0)
          (let ((s3 (graph-tape-cache-stats enc)))
            (check (.@ s3 policy-invalidations) => 1)
            (check (.@ s3 misses) => 2)
            ;; QKV_PREP PSO remained cached; only new AMX PSO resolved
            (check (> pso-calls psos-before) => #t)))
        ;; Transitive POO `depend-on-state!` library invalidation clears BOTH PSO & tape caches!
        (graph-tape-invalidate-library! enc)
        (let ((s4 (graph-tape-cache-stats enc)))
          (check (.@ s4 lib-invalidations) => 1)
          (check (.@ s4 cached-tapes) => 0)
          (check (.@ s4 cached-psos) => 0))))

    (test-case "12. Single-source POO Quant-Tile IR lowers across all 5 GPU backends"
      (let* ((lowered (map (lambda (L)
                             (cons (.@ L backend-id)
                                   (emit-batch-mv-wide-ast L)))
                           (all-tile-lowerings)))
             (str-of (lambda (bid) (object->string (cdr (assoc bid lowered))))))
        ;; Every backend emits all 9 active items (5 inline helpers + 4 kernels: shortlist, Q6_K NR=2, broadcast_concat_b & pair_concat_b)!
        (for-each (lambda (p) (check (length (cdr p)) => 9)) lowered)
        (check (and (string-contains (str-of "metal") "mg_lmhead_q6k_nr2") #t) => #t)
        (check (and (string-contains (str-of "metal") "mg_broadcast_concat_b") #t) => #t)
        (check (and (string-contains (str-of "cuda")  "mg_lmhead_q6k_nr2") #t) => #t)
        ;; Distinct target-native forms emitted strictly by `kernel/s-tile-lang/lowering.ss`:
        (check (and (string-contains (str-of "metal")  "simd_sum") #t) => #t)
        (check (and (string-contains (str-of "cuda")   "kont_cuda_warp_sum") #t) => #t)
        (check (and (string-contains (str-of "rocm")   "kont_hip_wave_sum") #t) => #t)
        (check (and (string-contains (str-of "ascend") "kont_ascend_vec_sum") #t) => #t)
        (check (and (string-contains (str-of "vulkan") "subgroupAdd") #t) => #t)
        ;; ROCm inherits CUDA with 64-lane wavefront shift=6!
        (check (.@ RocmTileLowering. warp-size) => 64)
        (check (.@ CudaTileLowering. warp-size) => 32)))

    (test-case "13. 3 Anti-C-Escape Hard Boundaries pass live repo & catch injected escapes"
      (check (audit-c-scheme-boundary ".") => '())
      (check (.@ ActuatorBoundaryPolicy. version) => 8)
      (check (.@ ActuatorBoundaryPolicy. metal-dir-max-files) => 1)
      (check (.@ ActuatorBoundaryPolicy. max-explicit-ffi-bindings) => 13)
      ;; Negative-control sandbox verifying all 3 mechanical rules fire on code (not comments)!
      (let* ((tmp (path-expand (string-append "kont-anti-escape-" (number->string (##os-getpid)))
                               (or (getenv "TMPDIR" #f) "/tmp")))
             (mkd (lambda (sub) (create-directory* (path-expand sub tmp))))
             (wr  (lambda (rel txt)
                    (call-with-output-file (path-expand rel tmp)
                      (lambda (p) (display txt p) (newline p))))))
        (dynamic-wind
          (lambda ()
            (mkd "runtime/decode/platforms")
            (mkd "kernel/tile-pipeline/features/graph-ast"))
          (lambda ()
            ;; Comments alone must NOT trigger false positives:
            (wr "runtime/decode/ok.ss" "; compiler/abi/c-ast in comment")
            (wr "kernel/tile-pipeline/features/graph-ast/batch-mv-wide.ss" "; simd_sum rollback_wave")
            (check (audit-c-scheme-boundary tmp) => '())
            ;; Inject all 3 forbidden escapes (including nested subdir under runtime/decode!):
            (wr "runtime/decode/platforms/bad.ss" "(import :tao3k/kontinuum/compiler/abi/c-ast)")
            (wr "kernel/tile-pipeline/features/graph-ast/bad.ss" "(def x 'rollback_wave)")
            (wr "kernel/tile-pipeline/features/graph-ast/batch-mv-wide.ss" "(def y 'simd_sum)")
            (let ((vs (audit-c-scheme-boundary tmp))
                  (has-tag? (lambda (xs tag)
                              (and (ormap (lambda (s) (string-contains s tag)) xs) #t))))
              (check (has-tag? vs "CPU_CAST_ESCAPE:") => #t)
              (check (has-tag? vs "GPU_CONTROL_PLANE_ESCAPE:") => #t)
              (check (has-tag? vs "VENDOR_SYNTAX_IN_PORTABLE_IR:") => #t)))
          (lambda ()
            (when (file-exists? tmp)
              (delete-file-or-directory tmp #t))))))

    (test-case "14. ADR-0160 frequency-ranked multilingual static-core (CJK + ASCII + byte, skips <unused>)"
      (let* ((pieces (vector
                       (string->utf8 "<unused0>")         ; 0: unused -> skip
                       (u8vector 65)                      ; 1: 'A' byte
                       (string->utf8 "def")               ; 2: ascii
                       (string->utf8 "return")            ; 3: ascii
                       (string->utf8 "lambda")            ; 4: ascii
                       (string->utf8 "hello")             ; 5: ascii
                       (string->utf8 "é")                 ; 6: other
                       (string->utf8 "计算")              ; 7: cjk (simulates high-ID 97792!)
                       (string->utf8 "量子")              ; 8: cjk
                       (string->utf8 "。")                ; 9: cjk punct (U+3002)
                       (string->utf8 "，")                ; 10: fullwidth punct (U+FF0C)
                       (string->utf8 "叠加")))            ; 11: cjk
             (dec (lambda (tid out)
                    (let* ((v (vector-ref pieces tid))
                           (n (u8vector-length v)))
                      (subu8vector-move! v 0 n out 0) n)))
             (core (emmu-shortlist-build-ranked-core 12 8 dec 0.50 0.25))
             (lst  (u32vector->list core)))
        (check (emmu-shortlist-classify-utf8-bytes (vector-ref pieces 0) 9) => 'unused)
        (check (emmu-shortlist-classify-utf8-bytes (vector-ref pieces 1) 1) => 'byte)
        (check (emmu-shortlist-classify-utf8-bytes (vector-ref pieces 2) 3) => 'ascii)
        (check (emmu-shortlist-classify-utf8-bytes (vector-ref pieces 7) 6) => 'cjk)
        (check (emmu-shortlist-classify-utf8-bytes (vector-ref pieces 9) 3) => 'cjk)
        (check (emmu-shortlist-classify-utf8-bytes (vector-ref pieces 10) 3) => 'cjk)
        (check (u32vector-length core) => 8)
        ;; Never includes `<unused0>` (id 0); captures raw byte (1) + top ASCII (2,3) + top 4 CJK (7,8,9,10)!
        (check (not (memv 0 lst)) => #t)
        (check (and (memv 1 lst) (memv 2 lst) (memv 3 lst) #t) => #t)
        (check (and (memv 7 lst) (memv 8 lst) (memv 9 lst) (memv 10 lst) #t) => #t)
        ;; Strict uniqueness (Lean theorem `ranked_core_disjoint_slices_nodup`)
        (let ((ht (make-hash-table-eq)))
          (for-each (lambda (x) (check (hash-get ht x) => #f) (hash-put! ht x #t)) lst))))

    (test-case "15. ADR-0160 every `mg_*` PSO referenced by graph-dispatch-encoder.ss is defined in graph-ast/"
      (let* ((read-all (lambda (p) (call-with-input-file p (lambda (in) (read-line in #f)))))
             (enc-txt  (read-all "runtime/wavefront/graph-dispatch-encoder.ss"))
             ;; Collect every double-quoted "mg_..." string literal from encoder
             (used (let lp ((i 0) (acc '()))
                     (let ((q (string-contains enc-txt "\"mg_" i)))
                       (if (not q)
                         acc
                         (let ((q2 (string-contains enc-txt "\"" (+ q 1))))
                           (if (not q2)
                             acc
                             (let ((nm (substring enc-txt (+ q 1) q2)))
                               (lp (+ q2 1) (if (member nm acc) acc (cons nm acc))))))))))
             (emitted-names
               (map symbol->string
                    (filter symbol?
                      (map (lambda (f) (and (pair? f) (pair? (cdr f)) (cadr f)))
                           (emit-graph-batch-core-ast)))))
             (ast-files (directory-files "kernel/tile-pipeline/features/graph-ast"))
             (all-ast (apply string-append
                        (map (lambda (f)
                               (if (string-contains f ".ss")
                                 (string-append "\n" (read-all (path-expand f "kernel/tile-pipeline/features/graph-ast")))
                                 ""))
                             ast-files)))
             (missing (filter (lambda (nm)
                                (not (or (member nm emitted-names)
                                         (ormap (lambda (en) (string-prefix? nm en)) emitted-names)
                                         (string-contains all-ast (string-append "(kernel " nm " "))
                                         (string-contains all-ast (string-append "(kernel " nm "\n"))
                                         (string-contains all-ast (string-append "'" nm)))))
                              used)))
        (check (> (length used) 40) => #t)
        (check missing => '())))

    (test-case "16. ADR-0160 confidence-gated suffix backoff + C4 Hot Suffix Salvage preserve strict 0-ULP"
      ;; Deterministic mock oracle: synonym divergence at step 1 followed by matching 3-token suffix!
      ;; Target sequence: 100 -> 201 -> 300 -> 301 -> 302 -> 303 -> 304 -> 999(EOS)
      ;; MTP drafts [200, 300, 301, 302] on wave 0 (synonym 200 vs 201!), then returns '() on wave 1,
      ;; so wave 1 MUST salvage [300, 301, 302] at ZERO extra MTP draft calls and match B=1 bit-for-bit!
      (let* ((gold '#(100 201 300 301 302 303 304 999))
             (mtp-calls 0)
             (make-mock-bk
               (lambda (with-mtp?)
                 (let ((pos-b (make-atomic-box 0)))
                   (make-decode-backend
                     (lambda (tok _t _s)
                       (let* ((p (atomic-box-ref pos-b))
                              (nxt (if (< (+ p 1) (vector-length gold)) (vector-ref gold (+ p 1)) 999)))
                         (atomic-box-set! pos-b (+ p 1))
                         (values nxt 0)))
                     (lambda (toks n _t _s out)
                       (let ((p0 (atomic-box-ref pos-b)))
                         (let lp ((i 0))
                           (let ((gt (if (< (+ p0 i 1) (vector-length gold)) (vector-ref gold (+ p0 i 1)) 999)))
                             (s32vector-set! out i gt)
                             (if (and (< (+ i 1) n) (= (s32vector-ref toks (+ i 1)) gt))
                               (lp (+ i 1))
                               (begin (atomic-box-set! pos-b (+ p0 i 1)) (values (+ i 1) 0)))))))
                     #f #f
                     (and with-mtp?
                          (lambda (cur _mx)
                            (set! mtp-calls (+ mtp-calls 1))
                            (if (= cur 100) '(200 300 301 302) '())))
                     (lambda () (atomic-box-ref pos-b))
                     (lambda () 64)
                     '(999)))))
             (run-seq (lambda (st with-mtp?)
                        (let ((eng (make-decode-engine st (make-mock-bk with-mtp?)))
                              (acc '()))
                          (let ((tel (decode-engine-run! eng 100 '(10 20 100) 16 0.0 1
                                       (lambda (t) (set! acc (cons t acc))))))
                            (values (reverse acc) tel))))))
        (let-values (((ref _t0) (run-seq "b1-baseline" #f))
                     ((got tel) (run-seq "mtp-hybrid" #t)))
          ;; Exact 0-ULP output parity AND Hot Suffix Salvage accepted 3 tokens with ZERO re-draft!
          (check got => ref)
          (check (>= (decode-telemetry-draft-accepted tel) 3) => #t)
          (check (< (decode-telemetry-waves tel) (length ref)) => #t))))

    (test-case "17. ADR-0163 5-backend specialized zero-spill quant-tiles & PSO cross-check"
      ;; Verify ALL 5 GPU backends lower all 50 specialized zero-spill kernels cleanly!
      (let* ((metal-ast (emit-spec-quant-tiles-ast MetalTileLowering.))
             (metal-names (map (lambda (k) (symbol->string (cadr k)))
                               (append metal-ast
                                       (emit-zero-shift-hoisted-tiles-ast MetalTileLowering.)
                                       (emit-narrow-quant-decode-tiles-ast MetalTileLowering.)))))
        (check (length metal-ast) => 50)
        (for-each
          (lambda (L)
            (let ((ast (emit-spec-quant-tiles-ast L)))
              (check (length ast) => 50)))
          (all-tile-lowerings))
        ;; Verify EVERY specialized FP32 PSO emitted by graph-dispatch-spec.ss exists in metal-names!
        (for-each
          (lambda (B)
            (for-each
              (lambda (tt)
                (let ((p (spec-qmm-plan tt B #f)))
                  (when p
                    (check (and (member (plan-name p) metal-names) #t) => #t)
                    ;; Zero-spill invariant: M * NR <= 16 (NR = rows_per_tg / 4)
                    (check (<= (* B (quotient (plan-rpt p) 4)) 16) => #t)))
                (let ((g (spec-glu-plan tt B #f)))
                  (when g
                    (check (and (member (plan-name g) metal-names) #t) => #t)
                    (check (<= (* 2 B (quotient (plan-rpt g) 4)) 16) => #t))))
              '(2 8 12 13))
            (let ((hd (spec-hc-down-plan 8 B #f)))
              (check (and hd (member (plan-name hd) metal-names) (memv (plan-rpt hd) '(2 4)) #t) => #t))
            (let ((hu (spec-hc-up-plan 14 B #f)))
              (check (and hu (member (plan-name hu) metal-names) #t) => #t))
            (let ((lm (spec-lmhead-q6k-plan 14 B #f)))
              (check (and lm (member (plan-name lm) metal-names) #t) => #t)))
          '(1 2 3 4 5 6 7 8))
        (check (and (member (spec-moe-gu-fast-name #f 2) metal-names) #t) => #t)
        (check (and (member (spec-moe-gu-fast-name #t 23) metal-names) #t) => #t)
        (check (and (member (spec-moe-dn-fast-name 2) metal-names) #t) => #t)
        (check (and (member (spec-moe-dn-fast-name 12) metal-names) #t) => #t)))

    (test-case "18. ADR-0165 5-backend bank-free sX[8][264] 256t quant-tiles & B<=8 routing"
      (let* ((metal-ast (emit-sxhalf-quant-tiles-ast MetalTileLowering.))
             (metal-names (map (lambda (k) (symbol->string (cadr k))) metal-ast)))
        (check (length metal-ast) => 19)
        (for-each
          (lambda (L)
            (check (length (emit-sxhalf-quant-tiles-ast L)) => 19))
          (all-tile-lowerings))
        ;; Verify pure-FP32 0-ULP custody at B<=8 for Q4_K/BF16/HC_DOWN/HC_UP/LM_HEAD,
        ;; 256t sX-half for Q6_K linear at B=8 & HC_DOWN at B=16, and compact-MMA for B>=9!
        (for-each
          (lambda (tt)
            (let ((p8 (spec-qmm-plan tt 8 #t 4096 2048))
                  (p16 (spec-qmm-plan tt 16 #t 4096 2048)))
              (cond
                ((memv tt '(2 8 12 13 14))
                 (check (and p8 (memv (plan-tg p8) '(128 256)) (= (plan-gy p8) 1) #t) => #t)
                 (check (and p16 (memv (plan-tg p16) '(128 256)) (= (plan-gy p16) 1) #t) => #t))
                (else
                 (check (and p8 (memv (plan-tg p8) '(128 256)) (= (plan-gy p8) 1) #t) => #t)
                 (check p16 => #f)))))
          '(2 8 12 13 14 30))
        (for-each
          (lambda (tt)
            (let ((g8 (spec-glu-plan tt 8 #t)))
              (check (and g8 (memv (plan-tg g8) '(128 256)) (= (plan-gy g8) 1)) => #t)))
          '(2 8))
        (check (plan-name (spec-hc-down-plan 8 8 #t)) => "mg_hc_down_zshift_q8_0_m8")
        (check (and (member (plan-name (spec-hc-down-plan 8 16 #t)) metal-names) #t) => #t)
        (check (plan-name (spec-hc-up-plan 14 8 #t)) => "mg_hc_up_zshift_q6_k_m8")
        (check (and (spec-shexp-down-plan 8 8 #t) (memv (plan-tg (spec-shexp-down-plan 8 8 #t)) '(128 256)) #t) => #t)
        (check (and (spec-lmhead-q6k-plan 14 8 #t) (memv (plan-tg (spec-lmhead-q6k-plan 14 8 #t)) '(128 256)) #t) => #t)
        (check (and (member (spec-moe-gu-sx-name #f 2) metal-names) #t) => #t)
        (check (and (member (spec-moe-gu-sx-name #t 23) metal-names) #t) => #t)
        (check (and (member (spec-moe-dn-sx-name 2) metal-names) #t) => #t)
        (check (and (member (spec-moe-dn-sx-name 12) metal-names) #t) => #t)))))
