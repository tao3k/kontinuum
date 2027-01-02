;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Beyond-Bandwidth (Above-Shannon BPAT) Architecture:
;;;   1. Adaptive Zero-OOV FR-Spec Capacity (`K_fr <= 65536`), Split-K `<= 8` regs/thread,
;;;      and Tail-Safe Bilingual Core Partition (zero `cjkN`/`asc` eviction on tail-pin).
;;;   2. Native Checkpoint Block-Horizon Alignment (`{4, 8, 16}`) & Zero-Cost Hybrid
;;;      Multi-Branch Tree Union (`dflash-graft-aux-branch!`) topological & dedup invariants.
;;;   3. Five-Backend Portable Parallel-Warp Coalescer Phase-3 Structural AST Lowering
;;;      across Metal, CUDA, ROCm, Ascend, and Vulkan (zero float atomics, `tg_best_g/e`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-coalesced-ind-cold-tiles)

(export beyond-bandwidth-frspec-hybrid-tree-and-warp-coalescer-pbt-test)

(def (%ast-has? tree sym)
  (cond
    ((eq? tree sym) #t)
    ((pair? tree) (or (%ast-has? (car tree) sym) (%ast-has? (cdr tree) sym)))
    (else #f)))

(def (%tree-valid? toks pars n)
  (and (fx>= n 1)
       (fx= (s32vector-ref pars 0) -1)
       (let lp ((i 1))
         (if (fx>= i n)
           #t
           (let ((p (s32vector-ref pars i))
                 (t (s32vector-ref toks i)))
             (and (fx>= p 0) (fx< p i)
                  (let dup ((j 1))
                    (cond
                      ((fx>= j i) #t)
                      ((and (fx= (s32vector-ref pars j) p)
                            (fx= (s32vector-ref toks j) t)) #f)
                      (else (dup (fx+ j 1)))))
                  (lp (fx+ i 1))))))))

(def beyond-bandwidth-frspec-hybrid-tree-and-warp-coalescer-pbt-test
  (test-suite "Beyond-Bandwidth FR-Spec, Hybrid Tree Union, & Parallel-Warp Coalescer PBT"

    (test-case "Adaptive FR-Spec K_fr <= 65536 respects RAM budget, 64-alignment, and Split-K 8-reg bound"
      (let ((sp (current-epistemic-collapse-think-oopp-spec)))
        (check (:- (.@ sp dflash-block-size) :fixnum) => 16)
        (check (:- (.@ sp dflash-frspec-k) :fixnum) => 88064)
        (check (:- (.@ sp dflash-draft-frspec-k) :fixnum) => 65536)
        (check (:- (.@ sp dflash-max-ram-mib) :fixnum) => 512))
      ;; Gemma-4-26B envelope (`H=2816, base=287MB, ram_lim=448MB`): full 65536 fits!
      (let ((k64 (dflash-adaptive-frspec-k 262144 65536 448 287 2816)))
        (check k64 => 65536)
        (check (fx= (fxmodulo k64 64) 0) => #t)
        (check (dflash-topk-splitk-count k64) => 32))
      ;; Tighter 384MB envelope gracefully shrinks below 65536 while staying 64-aligned and > 49152
      (let ((kt (dflash-adaptive-frspec-k 262144 65536 384 287 2816)))
        (check (fx>= kt 49152) => #t)
        (check (fx<= kt 65536) => #t)
        (check (fx= (fxmodulo kt 64) 0) => #t)
        (let ((bytes (* (fxquotient (fx+ kt 31) 32) (fxquotient 2816 64) 1152)))
          (check (<= bytes (* (- 384 287) 1048576)) => #t)))
      ;; Very tight envelope never crashes and stays >= 256
      (let ((kmin (dflash-adaptive-frspec-k 262144 65536 287 287 2816)))
        (check kmin => 256)))

    (test-case "Tail-safe bilingual core partition preserves core tokens under prompt tail-pinning"
      ;; Synthetic vocab: 0..255 ASCII bytes, 256..1255 CJK single, 1256..2255 CJK multi, 2256..4999 ASCII words
      (let* ((V 5000)
             (kfr 2048)
             (dec-fn (lambda (tid buf)
                       (cond
                         ((fx< tid 128) (u8vector-set! buf 0 tid) 1)
                         ((fx< tid 1256)
                          ;; 3-byte UTF-8 CJK ideograph `U+4E00` (`#xE4 #xB8 #x80`)
                          (u8vector-set! buf 0 #xE4) (u8vector-set! buf 1 #xB8) (u8vector-set! buf 2 #x80) 3)
                         ((fx< tid 2256)
                          ;; 6-byte 2-Hanzi CJK multi-char word
                          (u8vector-set! buf 0 #xE4) (u8vector-set! buf 1 #xB8) (u8vector-set! buf 2 #x80)
                          (u8vector-set! buf 3 #xE4) (u8vector-set! buf 4 #xB8) (u8vector-set! buf 5 #x81) 6)
                         (else
                          ;; 2-byte ASCII word `"ab"`
                          (u8vector-set! buf 0 97) (u8vector-set! buf 1 98) 2))))
             (sl (emmu-shortlist-build-ranked-core V kfr dec-fn 0.36 0.58 '(1 2)))
             (k-head (dflash-frspec-head-size kfr (fxmin 1024 (fxquotient kfr 8))))
             (core-ht (%build-frspec-core-set sl kfr))
             ;; Verify cjkN tokens (`1256..`) appear strictly inside `[0 .. k-head)`!
             (cjkn-in-head (let lp ((i 0) (cnt 0))
                             (if (fx>= i k-head) cnt
                               (let ((id (u32vector-ref sl i)))
                                 (lp (fx+ i 1) (if (and (fx>= id 1256) (fx< id 2256)) (fx+ cnt 1) cnt))))))
             (before-head (make-u32vector k-head 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i k-head)) (u32vector-set! before-head i (u32vector-ref sl i)))
        (check (fx> cjkn-in-head 200) => #t)
        ;; Pin 100 out-of-core tokens into tail: `[0 .. k-head)` MUST remain 100% bit-identical!
        (let-values (((added chg?) (dflash-plan-frspec-tail-pin! sl core-ht kfr V (iota 100 4500))))
          (check chg? => #t)
          (check (fx> added 0) => #t)
          (let ((same? (let lp ((i 0))
                         (or (fx>= i k-head)
                             (and (fx= (u32vector-ref sl i) (u32vector-ref before-head i))
                                  (lp (fx+ i 1)))))))
            (check same? => #t)))))

    (test-case "Native checkpoint block horizon alignment & zero-cost hybrid tree union invariants"
      (check (dflash-effective-block-size 16 16) => 16)
      (check (dflash-effective-block-size 16 8)  => 8)
      (check (dflash-effective-block-size 8  16) => 8)
      (check (dflash-effective-block-size 16 0)  => 16)
      ;; Dark-slot hybrid cap respects tile buckets & 8-slot orthogonal branch upgrade
      (check (dflash-hybrid-tree-target-cap 3 4 16) => 8)
      (check (dflash-hybrid-tree-target-cap 6 4 16) => 8)
      (check (dflash-hybrid-tree-target-cap 12 4 16) => 16)
      (check (dflash-hybrid-tree-target-cap 8 4 8) => 8)
      ;; Case A: Partial prefix agreement + orthogonal branch graft
      (let ((ot (s32vector 10 20 30 40 0 0 0 0 0 0 0 0 0 0 0 0))
            (op (s32vector -1  0  1  2 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1))
            (at (s32vector 10 20 99 100 101))
            (ap (s32vector -1  0  1   2   3)))
        (let-values (((nn nbr gn) (dflash-graft-aux-branch! ot op 4 0 at ap 5 16)))
          ;; Shared `(0->20)` once, grafted `99->100->101` under index `1` (`nn = 7`, `nbr = 1`, `gn = 3`)!
          (check nn => 7)
          (check nbr => 1)
          (check gn => 3)
          (check (%tree-valid? ot op nn) => #t)
          (check (s32vector-ref ot 4) => 99)
          (check (s32vector-ref op 4) => 1)
          (check (s32vector-ref ot 5) => 100)
          (check (s32vector-ref op 5) => 4)))
      ;; Case B: Exact duplicate chain grafts 0 redundant nodes
      (let ((ot (s32vector 10 20 30 40 0 0 0 0))
            (op (s32vector -1  0  1  2 -1 -1 -1 -1))
            (at (s32vector 10 20 30 40))
            (ap (s32vector -1  0  1  2)))
        (let-values (((nn nbr gn) (dflash-graft-aux-branch! ot op 4 0 at ap 4 8)))
          (check nn => 4)
          (check nbr => 0)
          (check gn => 0)
          (check (%tree-valid? ot op nn) => #t)))
      ;; Case C: `cjk2` non-shadowing against shallow `sx-ml <= 2` matches
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 3 0 2 4 'cjk2 2) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 3 1 2 4 'cjk2 2) => 'suffix))

    (test-case "Five-backend portable parallel-warp coalescer Phase-3 AST structural verification"
      (for-each
        (lambda (L)
          (let ((ast (%emit-moe-ind-coalesce-b L)))
            (check (%ast-has? ast 'tg_best_g) => #t)
            (check (%ast-has? ast 'tg_best_e) => #t)
            (check (%ast-has? ast 'tg_unmet)  => #t)
            (check (%ast-has? ast 'tg_u_act)  => #t)
            (check (%ast-has? ast 'tg_step_e) => #t)
            (check (%ast-has? ast 'tg_gain)   => #f)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.)))

    (test-case "Right-censored diffusion calibration, w4 tau priors, and u_cap=250% safety"
      ;; Full-wave 100% accept (`real-acc >= prop-width >= 2`) NEVER deflates and expands upward
      (let* ((q0 85197)
             (q1 (dflash-update-right-censored-cal-q16 q0 4 3.5 4))
             (q2 (dflash-update-right-censored-cal-q16 q1 4 3.8 4)))
        (check (fx> q1 q0) => #t)
        (check (fx> q2 q1) => #t)
        (check (fx<= q2 147456) => #t))
      ;; Uncensored `real-acc = 1` strictly auto-retreats toward 1.00x (`65536`)
      (let ((qdn (dflash-update-right-censored-cal-q16 120000 1 2.5 4)))
        (check (fx< qdn 120000) => #t)
        (check (fx>= qdn 65536) => #t))
      ;; Ceiling & floor bounds hold universally, and noise floor `p1 < 0.30` forces `1.00x`
      (check (fx= (dflash-update-right-censored-cal-q16 147456 8 1.5 8) 147456) => #t)
      (check (fx= (dflash-update-right-censored-cal-q16 65536 1 5.0 4) 65536) => #t)
      (check (fl< (flabs (fl- (dflash-calibrated-diffusion-el 2.20 0.25 8 147456) 2.20)) 1e-6) => #t)
      (check (fl<= (dflash-calibrated-diffusion-el 3.00 0.80 8 147456) 8.0) => #t)
      ;; Legacy 3-arg contract stays bounded at `108134`
      (check (fx<= (dflash-update-diffusion-cal-q16 108134 8 1.2) 108134) => #t)
      ;; Double-monotone `w4` coalesced `tau(lane, B)` priors & `u_cap = 250%`
      (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
        (let ((t2  (dflash-init-tau-for-regime #t #t lane 2))
              (t4  (dflash-init-tau-for-regime #t #t lane 4))
              (t8  (dflash-init-tau-for-regime #t #t lane 8))
              (t16 (dflash-init-tau-for-regime #t #t lane 16)))
          (check (and (fl< t2 t4) (fl< t4 t8) (fl< t8 t16)) => #t)))
      (check (fl< (dflash-init-tau-for-regime #t #t 0 8) (dflash-init-tau-for-regime #t #t 1 8)) => #t)
      (check (fl< (dflash-init-tau-for-regime #t #t 1 8) (dflash-init-tau-for-regime #t #t 2 8)) => #t)
      (check (:- (.@ WavefrontInRamStridedPolicy. speculative-union-cap-pct) :fixnum) => 150)
      ;; `B`-proportional union cap (`B=2 -> 10, B=4 -> 14, B=8 -> 20` on `K=8, E=128, pct=250`)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 2 8 128 250) => 10)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 4 8 128 250) => 14)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 6 8 128 250) => 18)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128 250) => 20))

    (test-case "Neural MTP primary-spine priority, Over-RAM B<=3 cap, and zero-dup-KV advance"
      ;; Over-RAM recurrent MoE strictly caps MTP verify width to `<= 3`
      (check (mtp-effective-verify-cap #t #t 16) => 3)
      (check (mtp-effective-verify-cap #t #t 2)  => 2)
      (check (mtp-effective-verify-cap #f #t 16) => 8)
      (check (mtp-effective-verify-cap #f #f 16) => 16)
      ;; Active neural `SubMsDraftSlotIface` beats stale `mb-pool` bigrams on primary spine!
      (let* ((pool (create-multi-branch-draft-pool 64))
             (_sd  (mb-pool-observe-pair! pool 10 20 999))
             (called? #f)
             (slot (make-closure-sub-ms-draft-slot-iface
                     (lambda (_root out max-j)
                       (set! called? #t)
                       (when (fx>= max-j 1) (s32vector-set! out 0 777))
                       (when (fx>= max-j 2) (s32vector-set! out 1 778))
                       (fxmin 2 max-j))
                     (lambda (_toks _n) (void))
                     (lambda () (void))))
             (ot   (make-s32vector 8 0))
             (op   (make-s32vector 8 -1)))
        (let-values (((vn br _gn)
                      (jacobi-build-multibranch-tree-v! pool 5 10 20 ot op 3 #t #f slot 1)))
          (check called? => #t)
          (check vn => 3)
          (check br => 0)
          (check (s32vector-ref ot 1) => 777)
          (check (s32vector-ref ot 2) => 778)
          (check (%tree-valid? ot op vn) => #t)))
      ;; Exact NextN MTP advance bonus predicate: ZERO duplicate KV / B=1 stalls!
      (check (mtp-advance-bonus-required? 1 0) => #f)
      (check (mtp-advance-bonus-required? 2 0) => #f)
      (check (mtp-advance-bonus-required? 1 2) => #f)
      (check (mtp-advance-bonus-required? 2 2) => #f)
      (check (mtp-advance-bonus-required? 3 2) => #t)
      (check (mtp-advance-bonus-required? 2 1) => #t))))
