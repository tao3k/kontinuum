;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        (only-in :clan/poo/object .get .cc)
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        (only-in "../../../../init.ss" Models)
        "../../../../models/spec/types.ss"
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/models/oracles/spec-batch-oracles
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/residency/features/quant-dispatch/dispatch
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime)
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
                        (let* ((c-ok (= (fp8-2d-block-matvec-f32! w-u8 s-f32 x-f32 y-c rows cols g bc) 1))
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

    (test-case "ADR-0045 PBT: chained FNV-64 prefix-block hashing Scheme == C11 == fan-out pool (80 cases)"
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
             (p1 (create-actor-worker-pool 1 16))
             (p4 (create-actor-worker-pool 4 16))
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
                    (fanout-pool-hash-prefix-blocks! p1 jobs tpb h1 c1 stride)
                    (fanout-pool-hash-prefix-blocks! p4 jobs tpb h4 c4 stride)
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
                name: 'scheme-vs-c11-fanout-prefix-block-fnv64-parity
                cases: 80 seed: 20260451)))
        (actor-worker-pool-close! p1)
        (actor-worker-pool-close! p4)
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
                         (arena (emmu-arena-create 8 64))
                         (radix (radix-create arena 4))
                         (b0 (emmu-slab-alloc! arena))
                         (b1 (emmu-slab-alloc! arena)))
                    ;; Insert two blocks, duplicate-insert b0 (must NOT double-retain!), pin b0 with TTL.
                    (let* ((i0 (radix-insert! radix 1001 b0 now))
                           (idup (radix-insert! radix 1001 b0 (+ now 1)))
                           (i1 (radix-insert! radix 1002 b1 (+ now 2)))
                           (pin-ok (radix-pin-ttl! radix 1001 (+ now 3) ttl))
                           ;; Evict at `now + 3 + dt`: b0 MUST survive (TTL pinned, even under huge ttl!), b1 evicted!
                           (ev1 (radix-evict-lru! radix (+ now 3 dt) 4))
                           (b0-still (radix-lookup radix 1001 (+ now 3 dt)))
                           (b1-gone  (radix-lookup radix 1002 (+ now 3 dt)))
                           (live-mid (radix-live-entries radix))
                           (_ (emmu-slab-release! arena b0))
                           (_ (emmu-slab-release! arena b1))
                           (_ (radix-destroy! radix))
                           (live-end (emmu-arena-live-blocks arena))
                           (_ (emmu-arena-destroy! arena)))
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

    (test-case "ADR-0046 PBT: Prefix-block Merkle LCP exactness, cross-scope isolation & fan-out W1==W4 parity (80 cases)"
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
                    (fanout-hash-prefix-batch! jobs tpb out1 nb1 nb 1)
                    (fanout-hash-prefix-batch! jobs tpb out4 nb4 nb 4)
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
                name: 'prefix-block-lcp-scope-isolation-and-fanout-parity
                cases: 80 seed: 20260462)))
        (shutdown-default-actor-pool!)
        (require-passed rep)))

    (test-case "ADR-0047 PBT: Bidirectional Scheme-vs-C11 UTF-8 decode parity & malformed continuation guard (80 cases)"
      (let* ((gen-u8
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 255) ;; b0
                      (gen.generator-integer-range 0 255) ;; b1
                      (gen.generator-integer-range 0 255) ;; b2
                      (gen.generator-integer-range 0 255) ;; b3
                      (gen.generator-integer-range 0 4)   ;; len
                      (gen.generator-integer-range 0 3)))) ;; lead-bias mode
             (spec-u8
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-u8
                (lambda (tup)
                  (let* ((raw0 (list-ref tup 0))
                         (b1 (list-ref tup 1))
                         (b2 (list-ref tup 2))
                         (b3 (list-ref tup 3))
                         (len (list-ref tup 4))
                         (mode (list-ref tup 5))
                         ;; Bias b0 across ASCII, 2-byte, 3-byte, 4-byte leads to test every branch
                         (b0 (cond
                              ((fx= mode 0) raw0)
                              ((fx= mode 1) (fxior #xC0 (fxand raw0 #x1F)))
                              ((fx= mode 2) (fxior #xE0 (fxand raw0 #x0F)))
                              (else         (fxior #xF0 (fxand raw0 #x07)))))
                         (buf (u8vector b0 b1 b2 b3))
                         (packed (bpe-decode-utf8-cp buf len))
                         (c-cp (fxarithmetic-shift-right packed 3))
                         (c-adv (fxand packed 7)))
                    (let-values (((o-cp o-adv) (oracle-utf8-decode-cp buf len)))
                      (and (fx= o-cp c-cp)
                           (fx= o-adv c-adv)
                           (if (fx= len 0)
                             (and (fx= c-adv 0) (fx= c-cp 0))
                             (and (fx>= c-adv 1) (fx<= c-adv len)))
                           (if (fx>= c-adv 2) (fx= (fxand b1 #xC0) #x80) #t)
                           (if (fx>= c-adv 3) (fx= (fxand b2 #xC0) #x80) #t)
                           (if (fx= c-adv 4) (fx= (fxand b3 #xC0) #x80) #t)))))
                spec-u8
                name: 'scheme-vs-c11-utf8-decode-and-continuation-guard
                cases: 80 seed: 20260471)))
        (require-passed rep)))

    (test-case "ADR-0047 PBT: Synthetic BPE [INST]/<|im_end|> special dispatch, greedy merge oracle & fan-out W1==W4 parity (80 cases)"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (rules '((116 104 0 256) (256 101 1 257) (97 110 2 258) (105 110 3 259)))
             (gen-bpe
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 6)   ;; n-reqs
                      (gen.generator-integer-range 4 10)  ;; repeats (ensures >1024B fan-out dispatch)
                      (gen.generator-integer-range 32 128) ;; stride (tests clamp & full encode)
                      (gen.generator-integer-range 1 500)))) ;; seed
             (spec-bpe
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-bpe
                (lambda (tup)
                  (let* ((nr (list-ref tup 0))
                         (reps (list-ref tup 1))
                         (stride (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (texts (make-vector nr ""))
                         (out1 (make-s32vector (fx* nr stride) -1))
                         (out4 (make-s32vector (fx* nr stride) -1))
                         (lens1 (make-s32vector nr -1))
                         (lens4 (make-s32vector nr -1)))
                    ;; Verify exact special-token & greedy BPE parity on canonical probe string
                    (let* ((probe (make-s32vector 8 -1))
                           (pn (c-kont-tok-encode-into-s32-off
                                 tok "[INST]the[/INST]<|im_end|>" probe 0 8))
                           (probe-ok (and (fx= pn 4)
                                          (fx= (s32vector-ref probe 0) 261)
                                          (fx= (s32vector-ref probe 1) 257)
                                          (fx= (s32vector-ref probe 2) 262)
                                          (fx= (s32vector-ref probe 3) 260)))
                           ;; Verify Scheme greedy merge oracle matches C11 on "the" & "than"
                           (m-the (oracle-bpe-greedy-merge '(116 104 101) rules))
                           (m-than (oracle-bpe-greedy-merge '(116 104 97 110) rules))
                           (c-than (make-s32vector 4 -1))
                           (n-than (c-kont-tok-encode-into-s32-off tok "than" c-than 0 4))
                           (oracle-ok (and (equal? m-the '(257))
                                           (equal? m-than '(256 258))
                                           (fx= n-than 2)
                                           (fx= (s32vector-ref c-than 0) 256)
                                           (fx= (s32vector-ref c-than 1) 258))))
                      (let rlp ((r 0))
                        (when (fx< r nr)
                          (let ((seg (string-append
                                       "[INST]the than thin in an "
                                       (number->string (fx+ sd (fx* r 13)))
                                       "[/INST]<|im_end|> ")))
                            (let rep-lp ((k 0) (acc '()))
                              (if (fx>= k reps)
                                (vector-set! texts r (apply string-append acc))
                                (rep-lp (fx+ k 1) (cons seg acc)))))
                          (rlp (fx+ r 1))))
                      (fanout-tokenize-batch! tok texts out1 lens1 stride 1)
                      (fanout-tokenize-batch! tok texts out4 lens4 stride 4)
                      (and probe-ok
                           oracle-ok
                           (let lchk ((r 0))
                             (if (fx>= r nr) #t
                               (let ((l1 (s32vector-ref lens1 r))
                                     (l4 (s32vector-ref lens4 r)))
                                 (and (fx= l1 l4)
                                      (fx>= l1 0)
                                      (fx<= l1 stride)
                                      (let ichk ((i 0))
                                        (if (fx>= i l1) #t
                                          (let ((idx (fx+ (fx* r stride) i)))
                                            (and (fx= (s32vector-ref out1 idx)
                                                      (s32vector-ref out4 idx))
                                                 (ichk (fx+ i 1))))))
                                      (lchk (fx+ r 1))))))))))
                spec-bpe
                name: 'bpe-special-dispatch-greedy-oracle-and-fanout-parity
                cases: 80 seed: 20260472)))
        (c-kont-tok-destroy tok)
        (shutdown-default-actor-pool!)
        (require-passed rep)))

    (test-case "ADR-0048 PBT: Bidirectional Scheme-vs-C11 Safetensors/GGUF parser bounds, align & traversal guards (80 cases)"
      (let* ((gen-fmt
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 2048)  ;; file-size
                      (gen.generator-integer-range 0 2048)  ;; hdr-len or pos
                      (gen.generator-integer-range 0 4096)  ;; alignment
                      (gen.generator-integer-range 0 7)     ;; shard-name case
                      (gen.generator-integer-range 0 1))))  ;; inject UINT64_MAX-5 wrap?
             (spec-fmt
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (names '#("model-00001-of-00002.safetensors"
                       "../escape.safetensors"
                       "sub/nested.safetensors"
                       "win\\back.safetensors"
                       ".hidden.safetensors"
                       "a..b.safetensors"
                       ""
                       "weights_fp8.safetensors"))
             (rep
              (pbt.check-property gen-fmt
                (lambda (tup)
                  (let* ((fsz (list-ref tup 0))
                         (raw-h (list-ref tup 1))
                         (align (list-ref tup 2))
                         (nidx (list-ref tup 3))
                         (wrap? (= (list-ref tup 4) 1))
                         (hlen (if wrap? (- #xffffffffffffffff 5) raw-h))
                         (max-h 1048576)
                         (o-hdr (oracle-st-hdr-bounds-valid? fsz hlen max-h))
                         (c-hdr (= (st-hdr-bounds-valid fsz hlen max-h) 1))
                         (o-aln (oracle-gguf-align-up raw-h align fsz))
                         (c-aln (gguf-align-up-checked raw-h align fsz))
                         (fname (vector-ref names nidx))
                         (o-fn (oracle-st-shard-filename-safe? fname))
                         (c-fn (= (st-shard-filename-safe fname) 1)))
                    (and (eq? o-hdr c-hdr)
                         (if wrap? (not c-hdr) #t)
                         (= o-aln c-aln)
                         (if (>= c-aln 0)
                           (and (>= c-aln raw-h)
                                (<= c-aln fsz)
                                (= (modulo c-aln align) 0))
                           #t)
                         (eq? o-fn c-fn))))
                spec-fmt
                name: 'scheme-vs-c11-format-mmap-parser-guards
                cases: 80 seed: 20260481)))
        (require-passed rep)))

    (test-case "ADR-0048 PBT: Bidirectional FNV-64 span oracle, fan-out W1==W4 span hashing & zero-copy u8 BPE parity (80 cases)"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (gen-sp
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 6)     ;; n-spans
                      (gen.generator-integer-range 64 256)  ;; span-len
                      (gen.generator-integer-range 1 500)   ;; seed
                      (gen.generator-integer-range 32 96)))) ;; bpe stride
             (spec-sp
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-sp
                (lambda (tup)
                  (let* ((ns (list-ref tup 0))
                         (slen (list-ref tup 1))
                         (sd (list-ref tup 2))
                         (stride (list-ref tup 3))
                         (tot (fx* ns slen))
                         (buf (make-u8vector tot 0))
                         (spans (make-vector ns #f))
                         (h1 (make-u64vector ns 0))
                         (h4 (make-u64vector ns 0)))
                    (let lp ((i 0))
                      (when (fx< i tot)
                        (u8vector-set! buf i (fxand (fx+ (fx* sd 37) (fx* i 13)) 255))
                        (lp (fx+ i 1))))
                    (let lp ((k 0))
                      (when (fx< k ns)
                        (vector-set! spans k (cons (fx* k slen) slen))
                        (lp (fx+ k 1))))
                    (fanout-hash-tensor-spans! buf spans h1 1)
                    (fanout-hash-tensor-spans! buf spans h4 4)
                    ;; Also verify OOB span returns 0 fail-closed
                    (let* ((oob-ok (and (= (format-fnv64-span-u8 buf tot 1) 0)
                                        (= (oracle-format-fnv64-span-u8 buf tot 1) 0)))
                           (span-ok
                            (let chk ((k 0))
                              (if (fx>= k ns) #t
                                (let* ((sp (vector-ref spans k))
                                       (oh (oracle-format-fnv64-span-u8 buf (car sp) (cdr sp))))
                                  (and (= (u64vector-ref h1 k) oh)
                                       (= (u64vector-ref h4 k) oh)
                                       (> oh 0)
                                       (chk (fx+ k 1)))))))
                           ;; Zero-copy u8vector BPE parity vs string BPE
                           (texts (make-vector ns ""))
                           (bspans (make-vector ns #f))
                           (btot 0))
                      (let lp ((k 0))
                        (when (fx< k ns)
                          (let ((s (string-append "[INST]the than in an "
                                                  (number->string (fx+ sd k))
                                                  "[/INST]<|im_end|>")))
                            (vector-set! texts k s)
                            (set! btot (fx+ btot (string-length s))))
                          (lp (fx+ k 1))))
                      (let ((u8p (make-u8vector btot 0)))
                        (let lp ((k 0) (off 0))
                          (when (fx< k ns)
                            (let* ((s (vector-ref texts k))
                                   (l (string-length s)))
                              (let cp ((i 0))
                                (when (fx< i l)
                                  (u8vector-set! u8p (fx+ off i) (char->integer (string-ref s i)))
                                  (cp (fx+ i 1))))
                              (vector-set! bspans k (cons off l))
                              (lp (fx+ k 1) (fx+ off l)))))
                        (let ((ids-s (make-s32vector (fx* ns stride) -1))
                              (len-s (make-s32vector ns -1))
                              (ids-u (make-s32vector (fx* ns stride) -1))
                              (len-u (make-s32vector ns -1)))
                          (fanout-tokenize-batch! tok texts ids-s len-s stride 1)
                          (fanout-tokenize-u8-batch! tok u8p bspans ids-u len-u stride 4)
                          (and oob-ok
                               span-ok
                               (equal? len-s len-u)
                               (equal? ids-s ids-u)))))))
                spec-sp
                name: 'span-fnv64-fanout-and-zerocopy-u8-bpe-parity
                cases: 80 seed: 20260482)))
        (c-kont-tok-destroy tok)
        (shutdown-default-actor-pool!)
        (require-passed rep)))

    (test-case "ADR-0049 PBT: Bidirectional Scheme-vs-C11 PLAS/FIFO parity, dup-prog reject & Radix UINT64_MAX evict (80 cases)"
      (let* ((gen-pl
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 8)   ;; n-progs
                      (gen.generator-integer-range 1 8)   ;; budget
                      (gen.generator-integer-range 0 1)   ;; use-plas?
                      (gen.generator-integer-range 1 500)))) ;; seed
             (spec-pl
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-pl
                (lambda (tup)
                  (let* ((np (list-ref tup 0))
                         (budget (list-ref tup 1))
                         (use-plas (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (sched (plas-create np))
                         (o-progs (make-vector np #f))
                         (act (make-s32vector np 1))
                         (pid (make-u32vector np 0))
                         (att (make-u32vector np 0))
                         (rem (make-u32vector np 0))
                         (arr (make-u64vector np 0))
                         (out-a (make-u32vector np 0)))
                    (let lp ((i 0))
                      (when (fx< i np)
                        ;; Descending distinct prog_ids to exercise deterministic tie-breaking!
                        (let* ((p-id (fx+ 100 (fx- np i)))
                               (r-toks (fx+ 1 (fxmodulo (fx+ sd (fx* i 7)) 5)))
                               (a-step (fxmodulo (fx+ sd (fx* i 3)) 3)))
                          (plas-submit! sched p-id r-toks a-step)
                          (u32vector-set! pid i p-id)
                          (u32vector-set! att i 0)
                          (u32vector-set! rem i r-toks)
                          (u64vector-set! arr i a-step)
                          (vector-set! o-progs i (vector #t p-id 0 r-toks a-step)))
                        (lp (fx+ i 1))))
                    ;; Duplicate active prog_id MUST be rejected fail-closed!
                    (let* ((dup-rej? (= (plas-submit! sched (fx+ 100 np) 3 0) 0))
                           (k1 (plas-step! sched budget use-plas))
                           (k2 (plas-step-arrays! np act pid att rem arr budget use-plas out-a 0 np))
                           (c-list1 (let lp ((i 0) (acc '()))
                                      (if (fx>= i k1) (reverse acc)
                                        (lp (fx+ i 1) (cons (plas-last-picked-at sched i) acc)))))
                           (c-list2 (let lp ((i 0) (acc '()))
                                      (if (fx>= i k2) (reverse acc)
                                        (lp (fx+ i 1) (cons (u32vector-ref out-a i) acc))))))
                      (let-values (((o-list _next) (oracle-plas-step o-progs budget (= use-plas 1))))
                        (plas-destroy! sched)
                        ;; Also test Radix LRU eviction of unpinned entry at last_access_ms == UINT64_MAX!
                        (let* ((ar (emmu-arena-create 4 64))
                               (rx (radix-create ar 2))
                               (b0 (emmu-slab-alloc! ar))
                               (_ (radix-insert! rx (+ 9000 sd) b0 #xffffffffffffffff))
                               (ev (radix-evict-lru! rx 100 1))
                               (_ (emmu-slab-release! ar b0))
                               (_ (radix-destroy! rx))
                               (live0 (emmu-arena-live-blocks ar))
                               (_ (emmu-arena-destroy! ar)))
                          (and dup-rej?
                               (= k1 k2)
                               (equal? c-list1 o-list)
                               (equal? c-list2 o-list)
                               (= ev 1)
                               (= live0 0)))))))
                spec-pl
                name: 'scheme-vs-c11-plas-fifo-and-radix-u64max
                cases: 80 seed: 20260491)))
        (require-passed rep)))

    (test-case "ADR-0049 PBT: Multi-shard persistent-pool fan-out PLAS W1==W4 parity & token conservation (80 cases)"
      (let* ((gen-sh
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 6)     ;; n-shards
                      (gen.generator-integer-range 128 200) ;; n-progs (total >= 512 triggers fan-out pool)
                      (gen.generator-integer-range 4 16)    ;; budget
                      (gen.generator-integer-range 1 500)))) ;; seed
             (spec-sh
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-sh
                (lambda (tup)
                  (let* ((ns (list-ref tup 0))
                         (np (list-ref tup 1))
                         (bgt (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (mk (lambda ()
                               (let ((v (make-vector ns #f)))
                                 (let slp ((s 0))
                                   (when (fx< s ns)
                                     (let ((act (make-s32vector np 1))
                                           (pid (make-u32vector np 0))
                                           (att (make-u32vector np 0))
                                           (rem (make-u32vector np 0))
                                           (arr (make-u64vector np 0)))
                                       (let plp ((i 0))
                                         (when (fx< i np)
                                           (u32vector-set! pid i (fx+ (fx* s 1000) (fx- np i)))
                                           (u32vector-set! att i (fxmodulo (fx+ sd s (fx* i 11)) 16))
                                           (u32vector-set! rem i (fx+ 1 (fxmodulo (fx+ sd (fx* i 5)) 10)))
                                           (u64vector-set! arr i (fxmodulo (fx+ sd s i) 8))
                                           (plp (fx+ i 1))))
                                       (vector-set! v s (vector np act pid att rem arr)))
                                     (slp (fx+ s 1))))
                                 v)))
                         (sh1 (mk))
                         (sh4 (mk))
                         (o1 (make-u32vector (fx* ns bgt) 0))
                         (o4 (make-u32vector (fx* ns bgt) 0))
                         (c1 (make-s32vector ns 0))
                         (c4 (make-s32vector ns 0)))
                    (fanout-plas-schedule-shards! sh1 bgt 1 o1 c1 bgt 1)
                    (fanout-plas-schedule-shards! sh4 bgt 1 o4 c4 bgt 4)
                    (and (equal? c1 c4)
                         (equal? o1 o4))))
                spec-sh
                name: 'fanout-multishard-plas-w1-eq-w4-parity
                cases: 80 seed: 20260492)))
        (shutdown-default-actor-pool!)
        (require-passed rep)))

    (test-case "ADR-0050 PBT: Bidirectional Scheme-vs-C11 12-dtype sizing, AWQ 0-ULP reject, subnormal MXFP4 & FWHT cap (80 cases)"
      (let* ((gen-dt
              (gen.generator-sequence
                (list (gen.generator-integer-range -1 12)   ;; dtype (-1..12 including OOB)
                      (gen.generator-integer-range 0 64)    ;; rows (incl 0)
                      (gen.generator-integer-range 0 512)   ;; cols (incl misaligned & 0)
                      (gen.generator-integer-range 1 500)))) ;; seed
             (spec-dt
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-dt
                (lambda (tup)
                  (let* ((dt (list-ref tup 0))
                         (r  (list-ref tup 1))
                         (c  (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (c-bytes (dtype-matrix-bytes dt r c))
                         (o-bytes (oracle-dtype-matrix-bytes dt r c))
                         ;; Concrete 64-bit overflow F32: 0xFFFFFFFF x 0xFFFFFFFF x 4 > UINT64_MAX -> 0
                         (ov-ok (= (dtype-matrix-bytes 0 #xffffffff #xffffffff) 0))
                         ;; Audit0ULP custody: AWQ_INT4 (9) MUST NOT advertise 0-ULP support
                         (awq-ok (= (dtype-supports-0ulp 9) 0))
                         (mxfp4-ok (= (dtype-supports-0ulp 10) 1))
                         ;; Subnormal MXFP4 guard: 1.0e-45f -> E8M0 code == 0 (never 255 NaN), finite dequant
                         (sub-src (make-f32vector 32 1.0e-45))
                         (sub-dst (make-u8vector 17 255))
                         (sub-deq (make-f32vector 32 0.0))
                         (q-ok (= (quant-mxfp4-rows-f32! sub-src sub-dst 0 1 32) 1))
                         (d-ok (= (dequant-rows-f32! 10 sub-dst sub-deq 0 1 32) 1))
                         (e-code (u8vector-ref sub-dst 0))
                         (e-oracle (oracle-mxfp4-shared-exp-safe 1.0e-45))
                         (deq-fin (finite? (f32vector-ref sub-deq (fxmodulo sd 32))))
                         ;; FWHT block-cap guard: block = 2^21 > 2^20 rejected fail-closed by both C11 & oracle
                         (fw-x (make-f32vector 4 1.0))
                         (fw-s (make-f32vector 4 1.0))
                         (fw-o (make-f32vector 4 0.0))
                         (big-blk (arithmetic-shift 1 21))
                         (fw-rej-ok (and (not (oracle-fwht-block-valid? big-blk big-blk))
                                         (= (fwht-f32! fw-x fw-s fw-o 1 big-blk big-blk 0) 0)
                                         (oracle-fwht-block-valid? 4 4)
                                         (= (fwht-f32! fw-x fw-s fw-o 1 4 4 0) 1))))
                    (and (= c-bytes o-bytes)
                         ov-ok awq-ok mxfp4-ok q-ok d-ok
                         (= e-code e-oracle)
                         (= e-code 0)
                         deq-fin fw-rej-ok)))
                spec-dt
                name: 'scheme-vs-c11-12dtype-awq-mxfp4-fwht-guard
                cases: 80 seed: 20260501)))
        (require-passed rep)))

    (test-case "ADR-0050 PBT: Persistent-pool fan-out MXFP4 quant & dequant W1==W4 parity & AWQ/Q4_0 fail-closed (80 cases)"
      (let* ((gen-sq
              (gen.generator-sequence
                (list (gen.generator-integer-range 32 48)   ;; rows (with cols >= 2048 -> >= 65536 triggers fan-out)
                      (gen.generator-integer-range 64 80)   ;; nb blocks of 32 (cols = 2048..2560)
                      (gen.generator-integer-range 1 500)))) ;; seed
             (spec-sq
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-sq
                (lambda (tup)
                  (let* ((rows (list-ref tup 0))
                         (nb   (list-ref tup 1))
                         (cols (fx* nb 32))
                         (sd   (list-ref tup 2))
                         (n-f32 (fx* rows cols))
                         (n-u8  (fx* rows (fx* nb 17)))
                         (src (make-f32vector n-f32 0.0))
                         (q1  (make-u8vector n-u8 0))
                         (q4  (make-u8vector n-u8 0))
                         (d1  (make-f32vector n-f32 0.0))
                         (d4  (make-f32vector n-f32 0.0)))
                    ;; Fill sparse deterministic spots + subnormal sentinel to keep 80 cases fast
                    (let lp ((i 0))
                      (when (fx< i n-f32)
                        (f32vector-set! src i
                          (if (fx= (fxand i 255) 0)
                            1.0e-44
                            (fl/ (exact->inexact (fx- (fxmodulo (fx+ sd i) 129) 64)) 16.0)))
                        (lp (fx+ i 17))))
                    (let* ((rq1 (fanout-quant-mxfp4-rows! src q1 rows cols 1))
                           (rq4 (fanout-quant-mxfp4-rows! src q4 rows cols 4))
                           (rd1 (fanout-dequant-rows-f32! 10 q1 d1 rows cols 1))
                           (rd4 (fanout-dequant-rows-f32! 10 q4 d4 rows cols 4))
                           ;; Reject AWQ_INT4 (9) & split-SoA Q4_0 (2) fail-closed
                           (rej-awq (= (fanout-dequant-rows-f32! 9 q1 d1 rows cols 4) 0))
                           (rej-q4  (= (fanout-dequant-rows-f32! 2 q1 d1 rows cols 4) 0))
                           (hq1 (format-fnv64-span-u8 q1 0 n-u8))
                           (hq4 (format-fnv64-span-u8 q4 0 n-u8)))
                      (and (= rq1 1) (= rq4 1) (= rd1 1) (= rd4 1)
                           rej-awq rej-q4
                           (= hq1 hq4)
                           (equal? q1 q4)
                           (= (f32vector-ref d1 0) (f32vector-ref d4 0))
                           (= (f32vector-ref d1 (fx- n-f32 1)) (f32vector-ref d4 (fx- n-f32 1)))))))
                spec-sq
                name: 'fanout-quant-mxfp4-w1-eq-w4-parity
                cases: 80 seed: 20260502)))
        (shutdown-default-actor-pool!)
        (require-passed rep)))))
