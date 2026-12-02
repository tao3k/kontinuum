;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .cc)
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        (only-in "../../../../init.ss" Models)
        "../../../../models/spec/types.ss"
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/models/oracles/spec-batch-oracles
        :tao3k/kontinuum/server/smp-pool
        :tao3k/kontinuum/server/smp-prep
        :tao3k/kontinuum/csrc/ffi)
(export models-spec-test)

(def models-spec-test
  (test-suite "Models.spec POO C4 prototype contract, KV block sizing & ADR-0045 Scheme/C11 Oracle PBT"
    (test-case "TransformerSpec. builds valid model-arch-config and rejects malformed contracts"
      (let* ((mod (.get Models spec))
             (tspec (.get mod TransformerSpec.))
             (to-cfg (.get mod model-spec->config))
             (kv-bytes (.get mod model-spec-kv-block-bytes))
             (resolve (.get mod model-spec-resolve-tensor-name))
             (cfg (to-cfg tspec)))
        (check (model-arch-config? cfg) => #t)
        (check (model-arch-config-head-dim cfg) => 64)
        (check (kv-bytes cfg 16 'f16) => 16384)
        (check (resolve cfg 'safetensors 'wq 0) => "model.layers.0.self_attn.q_proj.weight")
        (check (resolve cfg 'gguf 'wq 0) => "blk.0.attn_q.weight")
        (check (resolve cfg 'gguf 'tok-embed 0) => "token_embd.weight")
        ;; Sealed contract rejects invalid attention kind!
        (let ((bad (.cc tspec attention-kind: 'bogus)))
          (check (with-catch (lambda (_e) 'rejected) (lambda () (to-cfg bad) 'ok))
                 => 'rejected))))

    (test-case "ADR-0045 PBT: parametric 2D block-scaled FP8 matvec & GCD refinement Scheme vs C11 parity (80 cases)"
      (let* ((gen-2d
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 3)        ;; n_experts E
                      (gen.generator-integer-range 1 3)        ;; exp_rows factor (x16 -> 16/32/48)
                      (gen.generator-integer-range 1 2)        ;; cols factor (x16 -> 16/32)
                      (gen.generator-integer-range 0 1)        ;; br idx (16 or 32; tests 48 % 32 != 0 GCD!)
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-2d
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-2d
                (lambda (tup)
                  (let* ((n-exp (list-ref tup 0))
                         (exp-rows (* 16 (list-ref tup 1)))
                         (cols (* 16 (list-ref tup 2)))
                         (br (if (= (list-ref tup 3) 0) 16 32))
                         (bc 16)
                         (sd (list-ref tup 4))
                         (rows (* n-exp exp-rows))
                         (src-sr (quotient (+ exp-rows (- br 1)) br))
                         (scols (quotient (+ cols (- bc 1)) bc))
                         (exp-scales (make-vector (* n-exp src-sr scols) 1.0)))
                    ;; Populate per-expert scales and refine with exact GCD helper.
                    (let slp ((i 0) (st sd))
                      (when (< i (vector-length exp-scales))
                        (let ((s1 (modulo (+ (* st 1103515245) 12345) 2147483647)))
                          (vector-set! exp-scales i (+ 0.25 (* 0.125 (modulo s1 16))))
                          (slp (+ i 1) s1))))
                    (let-values (((g ref-scales)
                                  (oracle-fp8-2d-gcd-refine-scales exp-scales n-exp exp-rows br scols)))
                      (let* ((w-u8 (make-u8vector (* rows cols) 0))
                             (w-vec (make-vector (* rows cols) 0))
                             (s-f32 (make-f32vector (vector-length ref-scales) 0.0))
                             (x-f32 (make-f32vector cols 0.0))
                             (x-vec (make-vector cols 0.0))
                             (y-c   (make-f32vector rows 0.0)))
                        (let ilp ((i 0))
                          (when (< i (vector-length ref-scales))
                            (f32vector-set! s-f32 i (vector-ref ref-scales i))
                            (ilp (+ i 1))))
                        (let wlp ((i 0) (st (+ sd 17)))
                          (when (< i (* rows cols))
                            (let* ((s1 (modulo (+ (* st 1103515245) 12345) 2147483647))
                                   (b0 (modulo s1 256))
                                   ;; Avoid FP8 NaN sentinels (0x7F / 0xFF) for finite matvec parity.
                                   (b  (if (= (bitwise-and b0 #x7f) #x7f) #x38 b0)))
                              (u8vector-set! w-u8 i b)
                              (vector-set! w-vec i b)
                              (wlp (+ i 1) s1))))
                        (let xlp ((i 0) (st (+ sd 91)))
                          (when (< i cols)
                            (let* ((s1 (modulo (+ (* st 1103515245) 12345) 2147483647))
                                   (xv (/ (- (modulo s1 33) 16) 16.0)))
                              (f32vector-set! x-f32 i (exact->inexact xv))
                              (vector-set! x-vec i (f32vector-ref x-f32 i))
                              (xlp (+ i 1) s1))))
                        (let* ((c-ok (= (c-kont-fp8-2d-block-matvec-f32 w-u8 s-f32 x-f32 y-c rows cols g bc) 1))
                               (y-scm (oracle-fp8-2d-block-matvec-f32 w-vec ref-scales x-vec rows cols g bc))
                               ;; Also verify GCD-refined index matches unrefined per-expert scale!
                               (gcd-ok?
                                (let elp ((e 0))
                                  (if (= e n-exp)
                                    #t
                                    (and (let rlp ((r 0))
                                           (if (= r exp-rows)
                                             #t
                                             (let* ((gr (+ (* e exp-rows) r))
                                                    (idx-ref (oracle-fp8-2d-scale-index gr 0 g bc scols))
                                                    (idx-orig (+ (* e src-sr scols) (* (quotient r br) scols))))
                                               (and (= (vector-ref ref-scales idx-ref)
                                                       (vector-ref exp-scales idx-orig))
                                                    (rlp (+ r 1))))))
                                         (elp (+ e 1))))))
                               (matvec-ok?
                                (let cmp ((r 0))
                                  (cond
                                   ((= r rows) #t)
                                   ((> (abs (- (vector-ref y-scm r) (f32vector-ref y-c r)))
                                       (+ 1e-3 (* 1e-5 (abs (vector-ref y-scm r)))))
                                    #f)
                                   (else (cmp (+ r 1)))))))
                          (and c-ok gcd-ok? matvec-ok?))))))
                spec-2d
                name: 'scheme-vs-c11-fp8-2d-block-matvec-and-gcd-parity
                cases: 80 seed: 20260450)))
        (require-passed rep)))

    (test-case "ADR-0045 PBT: chained FNV-64 prefix-block hashing Scheme == C11 == SMP pool (80 cases)"
      (let* ((gen-ph
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 8)         ;; num requests R
                      (gen.generator-integer-range 1 6)         ;; full blocks per req
                      (gen.generator-integer-range 0 15)        ;; trailing partial tokens
                      (gen.generator-integer-range 1 999999)))) ;; seed
             (spec-ph
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (p1 (create-smp-worker-pool 1 16))
             (p4 (create-smp-worker-pool 4 16))
             (rep
              (pbt.check-property gen-ph
                (lambda (tup)
                  (let* ((r-cnt (list-ref tup 0))
                         (n-blks (list-ref tup 1))
                         (rem (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (tpb 16)
                         (n-toks (+ (* n-blks tpb) rem))
                         (stride n-blks)
                         (jobs (make-vector r-cnt #f))
                         (tok-vecs (make-vector r-cnt #f))
                         (h1 (make-u64vector (* r-cnt stride) 0))
                         (c1 (make-s32vector r-cnt 0))
                         (h4 (make-u64vector (* r-cnt stride) 0))
                         (c4 (make-s32vector r-cnt 0)))
                    (let rlp ((r 0))
                      (when (< r r-cnt)
                        (let ((sv (make-s32vector n-toks 0))
                              (tv (make-vector n-toks 0))
                              (salt (+ (* sd 1315423911) (* r 2654435761))))
                          (let ilp ((i 0))
                            (when (< i n-toks)
                              (let ((tok (modulo (+ sd (* r 97) (* i 31)) 65536)))
                                (s32vector-set! sv i tok)
                                (vector-set! tv i tok))
                              (ilp (+ i 1))))
                          (vector-set! jobs r (vector sv n-toks salt))
                          (vector-set! tok-vecs r (cons tv salt)))
                        (rlp (+ r 1))))
                    (smp-pool-hash-prefix-blocks! p1 jobs tpb h1 c1 stride)
                    (smp-pool-hash-prefix-blocks! p4 jobs tpb h4 c4 stride)
                    (and (equal? c1 c4)
                         (equal? h1 h4)
                         (let rcmp ((r 0))
                           (if (= r r-cnt)
                             #t
                             (let* ((pair (vector-ref tok-vecs r))
                                    (expected (oracle-prefix-block-hashes (car pair) tpb (cdr pair)))
                                    (base (* r stride)))
                               (and (= (s32vector-ref c4 r) n-blks)
                                    (let bcmp ((b 0))
                                      (cond
                                       ((= b n-blks) #t)
                                       ((not (= (u64vector-ref h4 (+ base b))
                                                (vector-ref expected b)))
                                        #f)
                                       (else (bcmp (+ b 1)))))
                                    (rcmp (+ r 1)))))))))
                spec-ph
                name: 'scheme-vs-c11-smp-prefix-block-fnv64-parity
                cases: 80 seed: 20260451)))
        (smp-worker-pool-close! p1)
        (smp-worker-pool-close! p4)
        (require-passed rep)))

    (test-case "ADR-0045 PBT: C11 Radix saturating TTL pin guard, dup-insert idempotence & LRU conservation (60 cases)"
      (let* ((gen-rx
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 100000) ;; now_ms
                      (gen.generator-integer-range 0 1)      ;; overflow-ttl? (tests UINT64_MAX saturation!)
                      (gen.generator-integer-range 1 500)))) ;; step delta
             (spec-rx
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-rx
                (lambda (tup)
                  (let* ((now (list-ref tup 0))
                         (sat? (= (list-ref tup 1) 1))
                         (dt (list-ref tup 2))
                         (ttl (if sat? #xfffffffffffffffe (+ dt 100)))
                         (arena (c-kont-arena-create 8 64))
                         (radix (c-kont-radix-create arena 4))
                         (b0 (c-kont-slab-alloc arena))
                         (b1 (c-kont-slab-alloc arena)))
                    ;; Insert two blocks, duplicate-insert b0 (must NOT double-retain!), pin b0 with TTL.
                    (let* ((i0 (c-kont-radix-insert radix 1001 b0 now))
                           (idup (c-kont-radix-insert radix 1001 b0 (+ now 1)))
                           (i1 (c-kont-radix-insert radix 1002 b1 (+ now 2)))
                           (pin-ok (c-kont-radix-pin-ttl radix 1001 (+ now 3) ttl))
                           ;; Evict at `now + 3 + dt`: b0 MUST survive (TTL pinned, even under huge ttl!), b1 evicted!
                           (ev1 (c-kont-radix-evict-lru radix (+ now 3 dt) 4))
                           (b0-still (c-kont-radix-lookup radix 1001 (+ now 3 dt)))
                           (b1-gone  (c-kont-radix-lookup radix 1002 (+ now 3 dt)))
                           (live-mid (c-kont-radix-live-entries radix))
                           (_ (c-kont-slab-release arena b0))
                           (_ (c-kont-slab-release arena b1))
                           (_ (c-kont-radix-destroy radix))
                           (live-end (c-kont-arena-live-blocks arena))
                           (_ (c-kont-arena-destroy arena)))
                      (and (= i0 1) (= idup 1) (= i1 1) (= pin-ok 1)
                           (= ev1 1)
                           (= b0-still b0)
                           (= b1-gone -1)
                           (= live-mid 1)
                           (= live-end 0)))))
                spec-rx
                name: 'c11-radix-saturating-ttl-and-lru-conservation
                cases: 60 seed: 20260452)))
        (require-passed rep)))

    (test-case "ADR-0046 PBT: Coalesced spec-batch packing, NULL-draft clamp & keep_blks tight cover (80 cases)"
      (let* ((gen-sb
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 8)    ;; n-reqs
                      (gen.generator-integer-range 1 32)   ;; max-batch
                      (gen.generator-integer-range 16 256) ;; max-seq-len
                      (gen.generator-integer-range 0 20)   ;; draft-stride
                      (gen.generator-integer-range 1 64)   ;; seed
                      (gen.generator-integer-range 16 32)))) ;; tpb
             (spec-sb
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-sb
                (lambda (tup)
                  (let* ((nr (list-ref tup 0))
                         (max-b (list-ref tup 1))
                         (max-s (list-ref tup 2))
                         (stride (list-ref tup 3))
                         (sd (list-ref tup 4))
                         (tpb (list-ref tup 5))
                         (reqs (make-vector nr #f)))
                    (let lp ((r 0))
                      (when (fx< r nr)
                        (let* ((pos (fxmodulo (fx+ (fx* sd 19) (fx* r 11)) max-s))
                               (rw (fxmodulo (fx+ sd (fx* r 5)) 18))
                               (unsat? (fx= (fxmodulo (fx+ sd r) 7) 0))
                               (null-d? (fx= (fxmodulo (fx+ sd (fx* r 3)) 5) 0)))
                          (vector-set! reqs r (vector pos rw unsat? null-d?)))
                        (lp (fx+ r 1))))
                    (let ((res (oracle-spec-batch-pack-wave reqs max-b max-s stride)))
                      (if (not res)
                        #t ;; Fail-closed rejection when non-UNSAT roots exceed max_batch
                        (let ((ew (vector-ref res 0))
                              (ro (vector-ref res 1))
                              (tot (vector-ref res 2)))
                          (and (<= tot max-b)
                               (let chk ((r 0) (acc 0))
                                 (if (fx>= r nr)
                                   (= acc tot)
                                   (let* ((req (vector-ref reqs r))
                                          (pos (vector-ref req 0))
                                          (unsat? (vector-ref req 2))
                                          (null-d? (vector-ref req 3))
                                          (w-r (vector-ref ew r))
                                          (kb (oracle-spec-batch-keep-blks pos (fx+ 1 w-r) tpb)))
                                     (cond
                                      (unsat? (and (= w-r 0) (chk (fx+ r 1) acc)))
                                      (else
                                       (and (if null-d? (= w-r 0) #t)
                                            (= (vector-ref ro r) acc)
                                            (<= w-r (min stride 15))
                                            (< (+ pos w-r) max-s)
                                            (>= kb 1)
                                            (>= (* kb tpb) (+ pos 1 w-r))
                                            (< (* (- kb 1) tpb) (+ pos 1 w-r))
                                            (chk (fx+ r 1) (+ acc 1 w-r))))))))))))))
                spec-sb
                name: 'spec-batch-pack-null-draft-and-keep-blks
                cases: 80 seed: 20260461)))
        (require-passed rep)))

    (test-case "ADR-0046 PBT: Prefix-block Merkle LCP exactness, cross-scope isolation & SMP W1==W4 parity (80 cases)"
      (let* ((gen-lcp
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 6)   ;; n-reqs
                      (gen.generator-integer-range 2 6)   ;; n-blocks
                      (gen.generator-integer-range 0 5)   ;; diverge-blk
                      (gen.generator-integer-range 1 999)))) ;; seed
             (spec-lcp
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-lcp
                (lambda (tup)
                  (let* ((nr (list-ref tup 0))
                         (nb (list-ref tup 1))
                         (div-k (min (list-ref tup 2) nb))
                         (sd (list-ref tup 3))
                         (tpb 16)
                         (plen (fx* nb tpb))
                         (saltA (oracle-prefix-scope-salt-u64 "domA|prin1"))
                         (jobs (make-vector nr #f))
                         (out1 (make-u64vector (fx* nr nb) 0))
                         (out4 (make-u64vector (fx* nr nb) 0))
                         (nb1 (make-s32vector nr 0))
                         (nb4 (make-s32vector nr 0)))
                    ;; Req 0 is reference; Req 1 shares exact `div-k` blocks then diverges.
                    (let rlp ((r 0))
                      (when (fx< r nr)
                        (let ((tv (make-s32vector plen 0)))
                          (let tlp ((i 0))
                            (when (fx< i plen)
                              (let ((base-tok (fxmodulo (fx+ (fx* sd 29) (fx* i 13)) 32000)))
                                (s32vector-set! tv i
                                  (if (and (fx= r 1) (fx>= i (fx* div-k tpb)))
                                    (fx+ base-tok 1)
                                    base-tok)))
                              (tlp (fx+ i 1))))
                          (vector-set! jobs r (vector tv plen saltA)))
                        (rlp (fx+ r 1))))
                    (smp-parallel-hash-prefix-batch! jobs tpb out1 nb1 nb 1)
                    (smp-parallel-hash-prefix-batch! jobs tpb out4 nb4 nb 4)
                    ;; Verify W1 == W4 bit-exact, LCP(req0, req1) == div-k, and cross-scope LCP == 0!
                    (let* ((parity-ok
                            (let cmp ((k 0))
                              (if (fx>= k (fx* nr nb)) #t
                                (and (= (u64vector-ref out1 k) (u64vector-ref out4 k))
                                     (cmp (fx+ k 1))))))
                           (h0 (make-vector nb 0))
                           (h1 (make-vector nb 0)))
                      (let cp ((k 0))
                        (when (fx< k nb)
                          (vector-set! h0 k (u64vector-ref out1 k))
                          (vector-set! h1 k (u64vector-ref out1 (fx+ nb k)))
                          (cp (fx+ k 1))))
                      (let* ((lcp (oracle-prefix-block-lcp-blocks h0 h1))
                             (other-salt (oracle-prefix-scope-salt-u64 "domB|prin2"))
                             (tv0 (vector-ref (vector-ref jobs 0) 0))
                             (v0 (let ((v (make-vector plen 0)))
                                   (let vl ((i 0))
                                     (when (fx< i plen)
                                       (vector-set! v i (s32vector-ref tv0 i))
                                       (vl (fx+ i 1))))
                                   v))
                             (h0-other (oracle-prefix-block-hashes v0 tpb other-salt))
                             (cross-lcp (oracle-prefix-block-lcp-blocks h0 h0-other)))
                        (and parity-ok
                             (= lcp div-k)
                             (= cross-lcp 0))))))
                spec-lcp
                name: 'prefix-block-lcp-scope-isolation-and-smp-parity
                cases: 80 seed: 20260462)))
        (shutdown-default-smp-pool!)
        (require-passed rep)))))
