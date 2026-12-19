;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 73 Real-Hardware Adversarial E2E Qualification Suite (`ADR-0120` / `REQ-CART-2..6`):
;;;   1. Dual-regime storage & mount FLOPs crossover (`Qwen4 128x128`: `L=85` WY vs `L=86` dense,
;;;      `L=16` >5x smaller, `L=63` FLOP boundary).
;;;   2. Exact Low-Rank Chunked-WY (`compile-gdn-lowrank-wy-cartridge`, `apply-gdn-lowrank-wy-to-state!`,
;;;      `expand-gdn-lowrank-wy->dense`) matching REAL ARM64 NEON `execute-gdn-wy-fused-fanout!` `< 1e-5`
;;;      on square (`32x32`), rectangular (`32x16`), Actor-Fanout `1W == 4W` `0-ULP`, and `alpha=0` hard reset!
;;;   3. Anti-forgery guard (`REQ-CART-3`): crafted `token_count = 0, lineage = '()` cartridge with
;;;      `A != I` or `B != 0` NEVER bypasses matrix multiply in `compose-gdn-cartridges`!
;;;   4. Extracted `gdn-cartridge-q8-codec.ss` transparent re-export identity (`eq?`).
;;;   5. Multi-layer `3:1` Hybrid Stack Cartridge Bundle (`6L` GDN + `2L` GQA AST Spine):
;;;      layer completeness `422`, mixed-tenant `u32` collision `403`, 1-bit tamper `422`,
;;;      non-commutative bundle composition `A|>B != B|>A`, and honest Lipschitz coupling gate
;;;      (`'exact-single-layer`, `'weak-coupling-direct`, `'reanchor-required`).

(import :std/test
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        (prefix-in :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec q8c-)
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-hybrid-bundle)

(export gdn-cartridge-lowrank-and-hybrid-bundle-e2e-test)

(def (%f32-copy (v : :f32vector))
  (let* ((n (f32vector-length v)) (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! c i (f32vector-ref v i)) (lp (fx+ i 1))))
    c))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((= (flonum->f32-bits (f32vector-ref a i))
                     (flonum->f32-bits (f32vector-ref b i)))
                  (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (md 0.0))
      (if (fx>= i n) md
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d md) d md)))))))

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (amp : :flonum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* amp (flsin (fl* (exact->inexact (fx+ i seed)) 0.193))))
        (lp (fx+ i 1))))
    v))

(def (%synth-pos (n : :fixnum) (seed : :fixnum) (base : :flonum) (span : :flonum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((u (fl* 0.5 (fl+ 1.0 (flcos (fl* (exact->inexact (fx+ i seed)) 0.149))))))
          (f32vector-set! v i (fl+ base (fl* span u))))
        (lp (fx+ i 1))))
    v))

(def gdn-cartridge-lowrank-and-hybrid-bundle-e2e-test
  (test-suite "Phase 73: ADR-0120 Low-Rank Chunked-WY, Anti-Forgery Identity & 3:1 Hybrid Bundles"

    (test-case "1. Dual-regime storage & mount FLOPs crossover + Q8 codec re-export identity"
      ;; Transparent re-export from split `gdn-cartridge-q8-codec.ss`
      (check (eq? gdn-cartridge-q8? q8c-gdn-cartridge-q8?) => #t)
      (check (eq? gdn-cartridge-q8-bytes q8c-gdn-cartridge-q8-bytes) => #t)
      (check (eq? gdn-cartridge-q8-seal q8c-gdn-cartridge-q8-seal) => #t)
      ;; Qwen4-35B-A3B (`dk = dv = 128`) exact boundaries proven in Lean 4 & SysML v2
      (check (gdn-dense-floats-per-head 128 128) => 32768)
      (check (gdn-wy-floats-per-head 16 128 128) => 6145)
      (check (< (* 5 (gdn-wy-floats-per-head 16 128 128)) 32768) => #t)
      (check (select-gdn-cartridge-repr 0 128 128) => 'dense-affine)
      (check (select-gdn-cartridge-repr 16 128 128) => 'lowrank-wy)
      (check (select-gdn-cartridge-repr 85 128 128) => 'lowrank-wy)
      (check (select-gdn-cartridge-repr 86 128 128) => 'dense-affine)
      (check (gdn-wy-apply-flops-faster? 63 128 128) => #t)
      (check (gdn-wy-apply-flops-faster? 64 128 128) => #f))

    (test-case "2. Exact Low-Rank Chunked-WY vs REAL ARM64 NEON, dense expansion, 1W==4W & alpha=0 reset"
      (let* ((pool (create-worker-slab-pool 4))
             (nh 4) (L 8) (dk 32) (dv 32) (hi42 (+ #x100000000 42))
             (ka (%synth-f32 (fx* nh (fx* L dk)) 101 0.21))
             (va (%synth-f32 (fx* nh (fx* L dv)) 202 0.34))
             (qa (make-f32vector (fx* nh (fx* L dk)) 0.0))
             (aa (%synth-pos (fx* nh L) 303 0.80 0.16))
             (ba (%synth-pos (fx* nh L) 404 0.12 0.22))
             (da (make-f32vector (fx* nh (fx* L dv)) 0.0))
             (oa (make-f32vector (fx* nh (fx* L dv)) 0.0))
             (s0 (%synth-f32 (fx* nh (fx* dk dv)) 505 0.18))
             (s-neon (%f32-copy s0))
             (s-wy1  (%f32-copy s0))
             (s-wy4  (%f32-copy s0))
             (s-exp  (%f32-copy s0))
             (s-sent (%f32-copy s0))
             (pl (compile-gdn-chunk-wave-plan nh L dk dv #f 4)))
        ;; Ground-truth ARM64 NEON `ADR-0094` execution
        (execute-gdn-wy-fused-fanout! pl s-neon qa ka va aa ba da oa pool L)
        ;; Compile Low-Rank WY (at L=8, dk=dv=32: 769 floats vs 2048 floats = 2.66x smaller!)
        (let-values (((ok c wy st)
                      (compile-gdn-lowrank-wy-cartridge "wy-8" nh L dk dv ka va aa ba hi42 "ps-wy")))
          (check (list ok c) => '(#t 200))
          (check (gdn-lowrank-wy? wy) => #t)
          (check (hash-get st "smaller_than_dense") => #t)
          (check (hash-get st "flops_faster") => #t)
          ;; Fail-closed u32 collision 403 & commit?: #f 0-ULP!
          (let-values (((o3 c3 r3) (apply-gdn-lowrank-wy-to-state! wy s-wy1 42 "ps-wy"))
                       ((or0 cr0 rr0) (apply-gdn-lowrank-wy-to-state! wy s-wy1 hi42 "ps-wy" commit?: #f)))
            (check (list o3 c3 or0 cr0) => '(#f 403 #t 200))
            (check (hash-get r3 "u32_domain_collided") => #t)
            (check (hash-get rr0 "state_mutated") => #f)
            (check (%f32-exact-eq? s-wy1 s-sent) => #t))
          ;; Apply 1W vs 4W Actor-Fanout: bit-exact 0-ULP AND matches NEON < 1e-5!
          (let-values (((o1 c1 _r1) (apply-gdn-lowrank-wy-to-state! wy s-wy1 hi42 "ps-wy"))
                       ((o4 c4 _r4) (apply-gdn-lowrank-wy-to-state! wy s-wy4 hi42 "ps-wy" slab-pool: pool)))
            (check (list o1 c1 o4 c4) => '(#t 200 #t 200))
            (check (%f32-exact-eq? s-wy1 s-wy4) => #t)
            (check (fl< (%f32-max-diff s-neon s-wy4) 1.0e-5) => #t))
          ;; Exact dense expansion matches NEON-compiled dense cartridge < 1e-5!
          (let-values (((eok ec dcrt) (expand-gdn-lowrank-wy->dense wy hi42 "ps-wy"))
                       ((nok nc ncrt _nst)
                        (compile-gdn-algebraic-cartridge-fanout! "dn-8" nh L dk dv ka va aa ba pool hi42 "ps-wy")))
            (check (list eok ec nok nc) => '(#t 200 #t 200))
            (check (fl< (%f32-max-diff (gdn-cartridge-a-f32 dcrt) (gdn-cartridge-a-f32 ncrt)) 1.0e-5) => #t)
            (check (fl< (%f32-max-diff (gdn-cartridge-b-f32 dcrt) (gdn-cartridge-b-f32 ncrt)) 1.0e-5) => #t)
            (let-values (((mok mc _mr) (apply-gdn-cartridge-to-state! dcrt s-exp hi42 "ps-wy")))
              (check (list mok mc) => '(#t 200))
              (check (fl< (%f32-max-diff s-exp s-wy1) 1.0e-5) => #t)))
          ;; 1-bit tamper in W_A rejected with 422 (`0-ULP`!)
          (let* ((wav (gdn-lowrank-wy-rec-wa-f32 wy))
                 (w0  (flonum->f32-bits (f32vector-ref wav 0)))
                 (s-t (%f32-copy s0)))
            (f32vector-set! wav 0 (f32-bits->flonum (bitwise-xor w0 1)))
            (let-values (((tok tc _tr) (apply-gdn-lowrank-wy-to-state! wy s-t hi42 "ps-wy")))
              (check (list tok tc) => '(#f 422))
              (check (%f32-exact-eq? s-t s0) => #t))))
        ;; Rectangular (dk=32, dv=16) + alpha=0.0 hard reset inside WY (zero divisions!)
        (let* ((rdk 32) (rdv 16) (rL 6)
               (rk (%synth-f32 (fx* 2 (fx* rL rdk)) 601 0.25))
               (rv (%synth-f32 (fx* 2 (fx* rL rdv)) 602 0.30))
               (rq (make-f32vector (fx* 2 (fx* rL rdk)) 0.0))
               (ra (%synth-pos (fx* 2 rL) 603 0.85 0.10))
               (rb (%synth-pos (fx* 2 rL) 604 0.15 0.20))
               (rd (make-f32vector (fx* 2 (fx* rL rdv)) 0.0))
               (ro (make-f32vector (fx* 2 (fx* rL rdv)) 0.0))
               (rs0 (%synth-f32 (fx* 2 (fx* rdk rdv)) 605 0.40))
               (rs-n (%f32-copy rs0)) (rs-w (%f32-copy rs0))
               (rpl (compile-gdn-chunk-wave-plan 2 rL rdk rdv #f 2)))
          (f32vector-set! ra 2 0.0)
          (f32vector-set! ra (fx+ rL 4) 0.0)
          (execute-gdn-wy-fused-fanout! rpl rs-n rq rk rv ra rb rd ro pool rL)
          (let-values (((ok c rwy rst)
                        (compile-gdn-lowrank-wy-cartridge "wy-rect-rst" 2 rL rdk rdv rk rv ra rb 77 "ps-r")))
            (check (list ok c) => '(#t 200))
            (check (hash-get rst "has_hard_reset") => #t)
            (let-values (((aok ac _ar) (apply-gdn-lowrank-wy-to-state! rwy rs-w 77 "ps-r")))
              (check (list aok ac) => '(#t 200))
              (check (fl< (%f32-max-diff rs-n rs-w) 1.0e-5) => #t))))))

    (test-case "3. REQ-CART-3 anti-forgery guard: crafted token_count=0 non-identity NEVER bypasses matmul"
      (let* ((nh 1) (dk 16) (dv 16) (dom 55) (ps "ps-af")
             (true-id (make-gdn-identity-cartridge "real-id" nh dk dv dom ps))
             ;; Forged `token_count = 0, lineage = '()` with `A = 2 * I` and `B = 0.5`!
             (af (make-f32vector (fx* dk dk) 0.0))
             (bf (make-f32vector (fx* dk dv) 0.5))
             (a2 (make-f32vector (fx* dk dk) 0.0))
             (b2 (make-f32vector (fx* dk dv) 1.0)))
        (let lp ((i 0))
          (when (fx< i dk)
            (f32vector-set! af (fx+ (fx* i dk) i) 2.0)
            (f32vector-set! a2 (fx+ (fx* i dk) i) 3.0)
            (lp (fx+ i 1))))
        (let ((forged (make-sealed-gdn-cartridge "forged-0" dom ps nh dk dv 0 #f af bf '()))
              (real-m (make-sealed-gdn-cartridge "real-m"   dom ps nh dk dv 4 #f a2 b2 '("real-m"))))
          (check (gdn-cartridge-exact-identity? true-id) => #t)
          (check (gdn-cartridge-exact-identity? forged)  => #f)
          ;; forged |> real-m MUST compute A = 3*2*I = 6*I and B = 3*0.5 + 1.0 = 2.5 (NOT bypass to real-m!)
          (let-values (((ok1 c1 lr) (compose-gdn-cartridges forged real-m))
                       ((ok2 c2 rl) (compose-gdn-cartridges real-m forged)))
            (check (list ok1 c1 ok2 c2) => '(#t 200 #t 200))
            (check (fl< (flabs (fl- (f32vector-ref (gdn-cartridge-a-f32 lr) 0) 6.0)) 1.0e-6) => #t)
            (check (fl< (flabs (fl- (f32vector-ref (gdn-cartridge-b-f32 lr) 0) 2.5)) 1.0e-6) => #t)
            ;; real-m |> forged MUST compute A = 2*3*I = 6*I and B = 2*1.0 + 0.5 = 2.5
            (check (fl< (flabs (fl- (f32vector-ref (gdn-cartridge-a-f32 rl) 0) 6.0)) 1.0e-6) => #t)
            (check (fl< (flabs (fl- (f32vector-ref (gdn-cartridge-b-f32 rl) 0) 2.5)) 1.0e-6) => #t)))))

    (test-case "4. REQ-CART-6 multi-layer 3:1 hybrid stack bundle (6L GDN + 2L GQA Spine) & coupling gate"
      (let* ((pool (create-worker-slab-pool 4))
             (nh 2) (dk 16) (dv 16) (dom 303) (hi303 (+ #x100000000 303)) (ps "ps-3to1")
             (mk-layer (lambda (tag seed len d p)
                         (let ((k (%synth-f32 (fx* nh (fx* len dk)) seed 0.20))
                               (v (%synth-f32 (fx* nh (fx* len dv)) (fx+ seed 50) 0.30))
                               (a (%synth-pos (fx* nh len) (fx+ seed 90) 0.85 0.10))
                               (b (%synth-pos (fx* nh len) (fx+ seed 130) 0.15 0.15)))
                           (let-values (((_ok _c ct _st)
                                         (compile-gdn-algebraic-cartridge-fanout!
                                           tag nh len dk dv k v a b pool d p)))
                             ct))))
             (layers-a (let lp ((i 0) (acc '()))
                         (if (fx>= i 6) (reverse acc)
                           (lp (fx+ i 1) (cons (mk-layer (string-append "a-L" (number->string i))
                                                         (fx+ 10 (fx* i 17)) 8 dom ps) acc)))))
             (layers-b (let lp ((i 0) (acc '()))
                         (if (fx>= i 6) (reverse acc)
                           (lp (fx+ i 1) (cons (mk-layer (string-append "b-L" (number->string i))
                                                         (fx+ 200 (fx* i 19)) 10 dom ps) acc)))))
             (spines-a '("spine-a-gqa0" "spine-a-gqa1"))
             (spines-b '("spine-b-gqa0" "spine-b-gqa1")))
        ;; Partial GDN layer list -> 422; partial GQA spines -> 422
        (let-values (((o1 c1 _r1) (make-hybrid-stack-cartridge-bundle "bad1" 6 2 (cdr layers-a) spines-a dom ps))
                     ((o2 c2 _r2) (make-hybrid-stack-cartridge-bundle "bad2" 6 2 layers-a '("only1") dom ps)))
          (check (list o1 c1 o2 c2) => '(#f 422 #f 422)))
        ;; Mixed-tenant u32-colliding layer 5 -> 403!
        (let ((bad-mix (append (let lp ((i 0) (xs layers-a) (acc '()))
                                 (if (fx= i 5) (reverse acc) (lp (fx+ i 1) (cdr xs) (cons (car xs) acc))))
                               (list (mk-layer "evil-L5" 999 8 hi303 ps)))))
          (let-values (((ok c r) (make-hybrid-stack-cartridge-bundle "mix" 6 2 bad-mix spines-a dom ps)))
            (check (list ok c) => '(#f 403))
            (check (hash-get r "u32_domain_collided") => #t)
            (check (hash-get r "layer_index") => 5)))
        ;; Build valid 6L GDN + 2L GQA bundles A and B
        (let-values (((oa ca ba) (make-hybrid-stack-cartridge-bundle "mod-a" 6 2 layers-a spines-a dom ps))
                     ((ob cb bb) (make-hybrid-stack-cartridge-bundle "mod-b" 6 2 layers-b spines-b dom ps)))
          (check (list oa ca ob cb) => '(#t 200 #t 200))
          (check (gdn-hybrid-bundle? ba) => #t)
          ;; Cross-tenant u32 verification rejected -> 403
          (let-values (((vo vc vr) (verify-hybrid-stack-bundle ba hi303 ps)))
            (check (list vo vc) => '(#f 403))
            (check (hash-get vr "u32_domain_collided") => #t))
          ;; Compose A|>B and B|>A: distinct seals (non-commutative!), weak coupling vs reanchor!
          (let-values (((oab cab mab pab)
                        (compose-hybrid-stack-bundles
                          ba bb base-drift-bps: 50 gain-bps: 100 tau-drift-bps: 1500 slab-pool: pool))
                       ((oba cba mba pba)
                        (compose-hybrid-stack-bundles
                          bb ba base-drift-bps: 300 gain-bps: 500 tau-drift-bps: 1500 slab-pool: pool)))
            (check (list oab cab oba cba) => '(#t 200 #t 200))
            (check (equal? (gdn-hybrid-bundle-seal mab) (gdn-hybrid-bundle-seal mba)) => #f)
            (check (gdn-hybrid-bundle-lineage mab) => '("mod-a" "mod-b"))
            (check (gdn-hybrid-bundle-lineage mba) => '("mod-b" "mod-a"))
            (check (hash-get pab "mode") => 'weak-coupling-direct)
            (check (hash-get pab "reanchor_required") => #f)
            (check (hash-get pab "reanchor_tokens") => 0)
            (check (hash-get pba "mode") => 'reanchor-required)
            (check (hash-get pba "reanchor_required") => #t)
            (check (> (hash-get pba "reanchor_tokens") 0) => #t))
          ;; Single-layer exactness check & 40L monotone coupling drift
          (let-values (((_o1 _c1 p1) (evaluate-cross-layer-coupling-policy 1 999 999))
                       ((_o2 _c2 p40) (evaluate-cross-layer-coupling-policy 40 120 200)))
            (check (hash-get p1 "mode") => 'exact-single-layer)
            (check (hash-get p1 "drift_bps") => 0)
            (check (<= (hash-get p40 "drift_bps") 10000) => #t)
            (check (hash-get p40 "reanchor_required") => #t))
          ;; 1-bit tamper inside layer 3 of bundle A rejected with 422!
          (let* ((l3 (vector-ref (gdn-hybrid-bundle-layer-carts ba) 3))
                 (af (gdn-cartridge-a-f32 l3))
                 (w  (flonum->f32-bits (f32vector-ref af 0))))
            (f32vector-set! af 0 (f32-bits->flonum (bitwise-xor w 1)))
            (let-values (((vo vc vr) (verify-hybrid-stack-bundle ba dom ps)))
              (check (list vo vc) => '(#f 422))
              (check (hash-get vr "layer_index") => 3)))))
      (displayln "PHASE73_E2E_OK adr0120_wy_and_hybrid_bundle=verified"))))
