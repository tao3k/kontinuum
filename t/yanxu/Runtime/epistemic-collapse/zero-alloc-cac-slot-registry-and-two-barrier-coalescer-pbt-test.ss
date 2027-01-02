;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite mirroring `ZeroAllocCacSlotRegistryAndTwoBarrierCoalescerLaw.lean`
;;; and `zero_alloc_cac_slot_registry_and_two_barrier_coalescer_spec.qnt`:
;;;   1. Zero-alloc 512-slot stamped open-addressed CAC scratch & `tok-ring-len` cache
;;;   2. Declarative model-blind catalog slot & tokenizer registry in `Server.DelimitedControl`
;;;   3. Two-barrier deterministic argmax coalescer (`st = 64, 32` + serial `0..31`)
;;;      5-backend `c-ast` lowering + 250 randomized tie-breaking parity trials.

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/types
        :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/objects
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config)

(export zero-alloc-cac-slot-registry-and-two-barrier-coalescer-pbt-test)

(def (%lcg-next st)
  (modulo (+ (* st 1103515245) 12345) 2147483648))

;; Exact reference hash-table trigram diversity over the trailing `win` tokens
(def (%ref-window-d3-bp ring len pos win min-n)
  (let* ((cap   (s32vector-length ring))
         (avail (fxmin len cap)))
    (if (fx< avail min-n)
      10000
      (let* ((w     (fxmin avail win))
             (start (fx- pos w))
             (seen  (make-hash-table))
             (total (fx- w 2)))
        (let lp ((i 0) (uniq 0))
          (if (fx>= i total)
            (fxquotient (fx* uniq 10000) (fxmax 1 total))
            (let* ((i0 (modulo (fx+ start i) cap))
                   (i1 (modulo (fx+ start i 1) cap))
                   (i2 (modulo (fx+ start i 2) cap))
                   (t0 (s32vector-ref ring i0))
                   (t1 (s32vector-ref ring i1))
                   (t2 (s32vector-ref ring i2))
                   (k  (+ (* (+ (* t0 524288) t1) 524288) t2)))
              (if (hash-get seen k)
                (lp (fx+ i 1) uniq)
                (begin
                  (hash-put! seen k #t)
                  (lp (fx+ i 1) (fx+ uniq 1)))))))))))

(def (%better-cand? g1 e1 g2 e2)
  (or (> g1 g2) (and (= g1 g2) (< e1 e2))))

(def (%ref-tree7-argmax gains)
  ;; 7-barrier binary tree reduction over 128 lanes (strides 64, 32, 16, 8, 4, 2, 1)
  (let ((bg (list->vector gains))
        (be (let ((v (make-vector 128 0)))
              (let lp ((i 0))
                (if (fx>= i 128) v (begin (vector-set! v i i) (lp (fx+ i 1))))))))
    (let slp ((st 64))
      (if (fx= st 0)
        (cons (vector-ref bg 0) (vector-ref be 0))
        (begin
          (let lp ((t 0))
            (when (fx< t st)
              (let ((g1 (vector-ref bg t))
                    (e1 (vector-ref be t))
                    (g2 (vector-ref bg (fx+ t st)))
                    (e2 (vector-ref be (fx+ t st))))
                (when (%better-cand? g2 e2 g1 e1)
                  (vector-set! bg t g2)
                  (vector-set! be t e2)))
              (lp (fx+ t 1))))
          (slp (fxarithmetic-shift-right st 1)))))))

(def (%two-barrier-argmax gains)
  ;; 2-barrier reduction (`st = 64, 32`) + thread-0 serial scan `1..31`
  (let ((bg (list->vector gains))
        (be (let ((v (make-vector 128 0)))
              (let lp ((i 0))
                (if (fx>= i 128) v (begin (vector-set! v i i) (lp (fx+ i 1))))))))
    (for-each
      (lambda (st)
        (let lp ((t 0))
          (when (fx< t st)
            (let ((g1 (vector-ref bg t))
                  (e1 (vector-ref be t))
                  (g2 (vector-ref bg (fx+ t st)))
                  (e2 (vector-ref be (fx+ t st))))
              (when (%better-cand? g2 e2 g1 e1)
                (vector-set! bg t g2)
                (vector-set! be t e2)))
            (lp (fx+ t 1)))))
      '(64 32))
    (let lp ((i 1) (mg (vector-ref bg 0)) (me (vector-ref be 0)))
      (if (fx>= i 32)
        (cons mg me)
        (let ((gi (vector-ref bg i))
              (ei (vector-ref be i)))
          (if (%better-cand? gi ei mg me)
            (lp (fx+ i 1) gi ei)
            (lp (fx+ i 1) mg me)))))))

(def (%find-k ast nm)
  (find (lambda (x) (and (pair? x) (pair? (cdr x)) (eq? (cadr x) nm))) ast))

(def (%ast-has? form target)
  (cond
    ((equal? form target) #t)
    ((pair? form) (or (%ast-has? (car form) target)
                      (%ast-has? (cdr form) target)))
    (else #f)))

(def zero-alloc-cac-slot-registry-and-two-barrier-coalescer-pbt-test
  (test-suite "Zero-Alloc CAC Scratch, Declarative Slot/Tokenizer Registry & 2-Barrier Coalescer"

    (test-case "Section 1: Zero-alloc 512-slot CAC scratch exact parity & stamp wrap-around"
      (let ((sess (create-causal-anti-collapse-session)))
        (check (s64vector-length (causal-anti-collapse-session-scratch-keys sess)) => 512)
        (check (u32vector-length (causal-anti-collapse-session-scratch-stamps sess)) => 512)
        ;; Force stamp wrap-around boundary (`#x3FFFFFFE -> #x3FFFFFFF -> wrap -> 1`)
        (set! (causal-anti-collapse-session-scratch-stamp sess) #x3FFFFFFE)
        (let lp ((step 0) (rng 42))
          (when (fx< step 240)
            (let* ((rng1 (%lcg-next rng))
                   ;; Mix periodic bursts and wide vocabulary across wrap-around (> 192 tokens)
                   (tok  (if (fx< (modulo step 40) 16)
                           (fx+ 100 (modulo step 5))
                           (modulo rng1 50000)))
                   (piece (if (fx= (modulo step 12) 11) " clause.\n" " tok")))
              (causal-anti-collapse-observe-token! sess tok)
              (causal-anti-collapse-observe-piece! sess piece)
              (when (fx= (modulo step 3) 2)
                (let* ((v     (causal-anti-collapse-step-wave! sess #f #f 8 -1))
                       (ring  (causal-anti-collapse-session-tok-ring sess))
                       (rlen  (causal-anti-collapse-session-tok-ring-len sess))
                       (rpos  (causal-anti-collapse-session-tok-ring-pos sess))
                       (ref96 (%ref-window-d3-bp ring rlen rpos 96 32))
                       (ref32 (%ref-window-d3-bp ring rlen rpos 32 18)))
                  (check (causal-anti-collapse-verdict-rolling-d3-bp v) => ref96)
                  (check (causal-anti-collapse-verdict-recent32-d3-bp v) => ref32)
                  ;; Cache coherence invariant: cached ring-len equals current tok-ring-len
                  (check (causal-anti-collapse-session-cached-d3-ring-len sess) => rlen)
                  ;; Second wave without new tokens hits the cache with identical result
                  (let ((v2 (causal-anti-collapse-step-wave! sess #f #f 8 -1)))
                    (check (causal-anti-collapse-verdict-rolling-d3-bp v2) => ref96)
                    (check (causal-anti-collapse-verdict-recent32-d3-bp v2) => ref32))))
              (lp (fx+ step 1) rng1))))
        ;; Stamp wrapped cleanly and remained strictly positive
        (check (fx> (causal-anti-collapse-session-scratch-stamp sess) 0) => #t)
        (check (fx< (causal-anti-collapse-session-scratch-stamp sess) 1000) => #t)))

    (test-case "Section 2: Declarative model-blind catalog slot & tokenizer registry"
      ;; Explicit slot in [1..16] overrides any model ID string or family name
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot" 4)) "acme-moe-120b") => 4)
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot" 1)) "qwen-custom-override") => 1)
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot" 2)) "gemma-custom-override") => 2)
      ;; Out-of-range explicit slot (0 or 17) falls through to slot_class
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot" 0) ("slot_class" "compact")) "nova-v1") => 1)
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot" 17) ("slot_class" "auxiliary")) "beacon-aux") => 3)
      ;; Declarative slot_class works for completely brandless model IDs
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot_class" "compact")) "nova-v1") => 1)
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot_class" "primary")) "atlas-r1") => 2)
      (check (delimited-gateway-resolve-catalog-slot (hash ("slot_class" "auxiliary")) "beacon-aux") => 3)
      ;; Generic slot-tokenizers registry resolves exact slot (including lazy thunk) without brand fields
      (let* ((reg (hash (1 'tok-slot-1)
                        (2 (lambda () 'tok-slot-2-lazy))
                        (4 'tok-slot-4-custom)))
             (gw  (.o slot-tokenizers: reg
                      tok-gemma: 'legacy-should-not-win-1
                      tok-qwen:  'legacy-should-not-win-2)))
        (check (gateway-resolve-slot-tokenizer gw 1) => 'tok-slot-1)
        (check (gateway-resolve-slot-tokenizer gw 2) => 'tok-slot-2-lazy)
        (check (gateway-resolve-slot-tokenizer gw 4) => 'tok-slot-4-custom)
        ;; Unknown slot falls back deterministically to slot 1
        (check (gateway-resolve-slot-tokenizer gw 9) => 'tok-slot-1))
      ;; Legacy gateway without `slot-tokenizers` still works seamlessly
      (let ((legacy-gw (.o tok-gemma: 'legacy-1 tok-qwen: 'legacy-2)))
        (check (gateway-resolve-slot-tokenizer legacy-gw 1) => 'legacy-1)
        (check (gateway-resolve-slot-tokenizer legacy-gw 2) => 'legacy-2)))

    (test-case "Section 3: Two-barrier argmax coalescer 5-backend lowering & 250-trial parity"
      ;; 5-backend AST & full C/GPU source lowering verification
      (for-each
        (lambda (L)
          (let* ((asts (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L))
                 (coal (%find-k asts 'mg_moe_ind_coalesce_b))
                 (src  (render-c-ast (tile-kernel-ast->c-tree (.@ L backend-id) coal))))
            (check (and coal #t) => #t)
            (check (and (string? src) (fx> (string-length src) 200)) => #t)
            ;; Two-barrier stride guard (`>= st (u 32)`) + serial 0..31 loop (`kg` / `ke`)
            (check (%ast-has? coal 'kg) => #t)
            (check (%ast-has? coal '(>= st (u 32))) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering. AscendTileLowering. VulkanTileLowering.))
      ;; 250 randomized tie-breaking trials proving bit-identical parity with 7-barrier binary tree
      (let lp ((trial 0) (rng 1337))
        (when (fx< trial 250)
          (let* ((modv (cond ((fx= trial 0) 1)        ;; all-zero ties!
                             ((fx< trial 80) 4)       ;; heavy ties
                             ((fx< trial 160) 16)     ;; moderate ties
                             (else 1000)))            ;; sparse unique maxima
                 (pair (let glp ((i 0) (st rng) (acc '()))
                         (if (fx>= i 128)
                           (cons st (reverse acc))
                           (let ((st1 (%lcg-next st)))
                             (glp (fx+ i 1) st1 (cons (modulo st1 modv) acc))))))
                 (rng1 (car pair))
                 (gs   (cdr pair)))
            (check (%two-barrier-argmax gs) => (%ref-tree7-argmax gs))
            (lp (fx+ trial 1) rng1)))))))
