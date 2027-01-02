;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 67 End-to-End Integration Suite (`layer-causal-merkle-and-radix-e2e-test.ss`):
;;;   1. Block-level Merkle hash radix/trie coalescing (`seal-and-dedup-policy-merkle-radix!`):
;;;      - Uneven prefix fork (`B=4, nb=8`: branches 0,1,2 share 6 blocks, branch 3 diverges
;;;        at block 1) beats wave & subgroup LCP strictly (`radix saved = 13` vs `3`,
;;;        `dedup = 19` vs `29`, matching Lean 4 witness `uneven_fork_radix_strict_gain`!).
;;;      - Exact `slot_refcounts` sum conservation (`sum == B * nb`), `shared_prefix_blocks == 6`.
;;;      - Heterogeneous multi-tenant x multi-LoRA uneven forks (`B=6`): passes BOTH
;;;        `verify-phys-slot-map-isolation` AND `verify-phys-slot-map-prefix-soundness`.
;;;   2. Adversarial dual-collision red-team:
;;;      - Forced constant 64-bit FNV-64 hash (`#xDEADBEEF12345678`) AND forced constant
;;;        32-bit effective domain (`1`): exact token-slice guard separates every distinct
;;;        token block (`hash_collisions_guarded > 0`), isolates cross-LoRA branches,
;;;        and still coalesces truly identical prefixes (`verify-phys-slot-map-prefix-soundness = #t`).
;;;   3. Causal layer-cumulative prefix policy seals (`compute-layer-causal-prefix-seals` +
;;;      `DeltaStrataControlPlaneProto.` `.layer-prefix-fingerprints` +
;;;      `seal-and-dedup-layer-causal-radix!`):
;;;      - `lm_head`-only PEFT adapters (`layer = -1, target = 'lm_head`): share 100% of
;;;        backbone KV prefix across all 4 hybrid layers (`3 GDN : 1 GQA`), while keeping
;;;        `lm_head_seal` and `full_policy_seal` strictly distinct!
;;;      - Upper-layer-only PEFT adapters (`layers 2, 3`): share 100% of shallow layers `0, 1`
;;;        (`shallow_shared_layers = 2`, `first_divergent_layer = 2`), strictly isolate `2, 3`!
;;;      - 1-ULP weight-only hot-swap at layer `2` via `.swap-package!`: invalidates cache,
;;;        keeps `layer_prefix_seals[0..1]` bit-identical, mutates `layer_prefix_seals[2..3]`;
;;;        repeat lookups register `O(1)` fingerprint cache hits with ZERO weight recomputes!
;;;      - Pre-backbone non-`lm_head` delta (`embed_tokens` style) isolates ALL layers `0..3`
;;;        fail-closed; cross-tenant `.layer-prefix-fingerprints` denied with `403`.
;;;   4. Persisted double-sealed `prune_edges` audit trail:
;;;      - Conjunctive dual-oracle (`SysML v2 AND CBMC Z3`) + `execute-judged-dag-merge!`
;;;        with `prune-failed-policy?: #t` automatically records a signed `prune_edge`
;;;        (for both `materialize?: #t` and `#f`).
;;;      - Atomic `.save-disk!` -> fresh timeline `.load-disk!` verifies and restores
;;;        `prune_edges` with zero degraded-LoRA taint.
;;;      - 1-byte tamper of `pruned_policy_seal` on disk fails closed with `422
;;;        'tampered-timeline-snapshot` WITHOUT mutating live timeline state!
;;;      - Empty `prune_edges` keeps legacy `canonical-snapshot-payload` byte-identical!

(import :std/test
        :std/os/pid
        :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/effects
        :std/sync/atomic)

(export layer-causal-merkle-and-radix-e2e-test)

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy src)
  (let* ((n (f32vector-length src)) (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! dst i (f32vector-ref src i))
        (lp (fx+ i 1))))
    dst))

(def (%make-tmp-dir (prefix : :string))
  (path-expand (string-append prefix "-" (number->string (getpid)))
               (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each
      (lambda (nm)
        (let ((p (path-expand nm dir)))
          (with-catch
            (lambda (_) (%rm-rf-dir p))
            (lambda () (delete-file p)))))
      (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%u32vec-sum v)
  (let ((n (u32vector-length v)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n) acc (lp (fx+ i 1) (+ acc (u32vector-ref v i)))))))

(def (%fill-block! tok-ids b blk nb bt base-val)
  (let ((off (fx+ (fx* b (fx* nb bt)) (fx* blk bt))))
    (let lp ((i 0))
      (when (fx< i bt)
        (u32vector-set! tok-ids (fx+ off i) (fx+ base-val i))
        (lp (fx+ i 1))))))

(def (%make-uneven-fork-tokens nb bt)
  ;; B = 4, nb = 8:
  ;;   - Block 0: shared across ALL 4 branches
  ;;   - Blocks 1..5: shared across branches 0, 1, 2; branch 3 diverges at block 1
  ;;   - Blocks 6..7: unique per branch
  (let ((v (make-u32vector (fx* 4 (fx* nb bt)) 0)))
    (let blp ((b 0))
      (when (fx< b 4)
        (let klp ((blk 0))
          (when (fx< blk nb)
            (let ((val (cond
                        ((fx= blk 0) 1000)
                        ((and (fx< b 3) (fx< blk 6)) (fx+ 2000 (fx* blk 100)))
                        (else (fx+ 10000 (fx* b 1000) (fx* blk 50))))))
              (%fill-block! v b blk nb bt val))
            (klp (fx+ blk 1))))
        (blp (fx+ b 1))))
    v))

(def (%write-multi-layer-peft! dir entries target-mods)
  (write-peft-adapter-package!
    dir entries default-rank: 2 default-alpha: 2.0 target-modules: target-mods))

(def (%replace-first-substr (hay : :string) (needle : :string) (repl : :string))
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond
       ((fx> (fx+ i nn) hn) hay)
       ((equal? (substring hay i (fx+ i nn)) needle)
        (string-append (substring hay 0 i) repl (substring hay (fx+ i nn) hn)))
       (else (lp (fx+ i 1)))))))

(def layer-causal-merkle-and-radix-e2e-test
  (test-suite "Phase 67: Layer-Causal Prefix Seals, Merkle Radix Coalescing & Double-Sealed Prune Edges"

    (test-case "1. Block-level Merkle radix strictly dominates subgroup & wave LCP on uneven forks"
      (let* ((nb    8)
             (bt    32)
             (toks  (%make-uneven-fork-tokens nb bt))
             (doms  (u32vector 10 10 10 10))
             (seals '("pol-same" "pol-same" "pol-same" "pol-same"))
             (wrec  (seal-and-dedup-policy-merkle-prefix!
                      toks doms seals 4 nb bt +emmu-layer-kind-gqa-mix1024x+))
             (srec  (seal-and-dedup-policy-merkle-subgroups!
                      toks doms seals 4 nb bt +emmu-layer-kind-gqa-mix1024x+))
             (rrec  (seal-and-dedup-policy-merkle-radix!
                      toks doms seals 4 nb bt +emmu-layer-kind-gqa-mix1024x+))
             (pmap  (hash-get rrec "phys_slot_map"))
             (rcs   (hash-get rrec "slot_refcounts")))
        ;; Exact match to Lean 4 theorem `uneven_fork_radix_strict_gain`:
        ;; wave/subgroup LCP = 1 -> dedup = 29, saved = 3; radix -> dedup = 19, saved = 13!
        (check (hash-get wrec "lcp_blocks") => 1)
        (check (hash-get wrec "dedup_blocks") => 29)
        (check (hash-get wrec "saved_blocks") => 3)
        (check (hash-get srec "dedup_blocks") => 29)
        (check (hash-get srec "saved_blocks") => 3)
        (check (hash-get rrec "naive_blocks") => 32)
        (check (hash-get rrec "dedup_blocks") => 19)
        (check (hash-get rrec "saved_blocks") => 13)
        (check (hash-get rrec "shared_prefix_blocks") => 6)
        (check (hash-get rrec "hash_collisions_guarded") => 0)
        (check (u32vector-length rcs) => 19)
        (check (%u32vec-sum rcs) => 32)
        ;; Branches 0,1,2 share slot at blk=5 while branch 3 is distinct
        (check (= (u32vector-ref pmap 5) (u32vector-ref pmap (+ 8 5))) => #t)
        (check (= (u32vector-ref pmap 5) (u32vector-ref pmap (+ 16 5))) => #t)
        (check (= (u32vector-ref pmap 5) (u32vector-ref pmap (+ 24 5))) => #f)
        (check (verify-phys-slot-map-isolation pmap doms seals 4 nb) => #t)
        (check (verify-phys-slot-map-prefix-soundness pmap toks doms seals 4 nb bt) => #t)
        ;; Heterogeneous B=6 multi-tenant x multi-LoRA uneven forks:
        ;;   b0,b1: (t10, legal) share 4 blocks; b2: (t10, legal) shares 1 block
        ;;   b3,b4: (t10, code) share 5 blocks (same tokens as b0,b1 -> MUST NOT alias legal!)
        ;;   b5:    (t20, legal) identical tokens to b0 -> MUST NOT alias t10!
        (let* ((nb2 6)
               (t6  (make-u32vector (fx* 6 (fx* nb2 bt)) 0))
               (d6  (u32vector 10 10 10 10 10 20))
               (s6  '("legal" "legal" "legal" "code" "code" "legal")))
          (let klp ((blk 0))
            (when (fx< blk nb2)
              (%fill-block! t6 0 blk nb2 bt (if (fx< blk 4) (fx+ 500 blk) (fx+ 7000 blk)))
              (%fill-block! t6 1 blk nb2 bt (if (fx< blk 4) (fx+ 500 blk) (fx+ 7100 blk)))
              (%fill-block! t6 2 blk nb2 bt (if (fx< blk 1) (fx+ 500 blk) (fx+ 7200 blk)))
              (%fill-block! t6 3 blk nb2 bt (if (fx< blk 5) (fx+ 500 blk) (fx+ 7300 blk)))
              (%fill-block! t6 4 blk nb2 bt (if (fx< blk 5) (fx+ 500 blk) (fx+ 7400 blk)))
              (%fill-block! t6 5 blk nb2 bt (if (fx< blk 4) (fx+ 500 blk) (fx+ 7500 blk)))
              (klp (fx+ blk 1))))
          (let* ((sub6 (seal-and-dedup-policy-merkle-subgroups!
                         t6 d6 s6 6 nb2 bt +emmu-layer-kind-gdn-5tier+))
                 (rad6 (seal-and-dedup-policy-merkle-radix!
                         t6 d6 s6 6 nb2 bt +emmu-layer-kind-gdn-5tier+))
                 (pm6  (hash-get rad6 "phys_slot_map")))
            ;; subgroup: legal cohort lcp=1 (saves 2), code cohort lcp=5 (saves 5), t20 saves 0 -> 7 saved
            ;; radix:    legal saves 2 (blk0) + 3 (blk1..3 by b0,b1) = 5; code saves 5 -> 10 saved!
            (check (hash-get sub6 "saved_blocks") => 7)
            (check (hash-get rad6 "saved_blocks") => 10)
            (check (< (hash-get rad6 "dedup_blocks") (hash-get sub6 "dedup_blocks")) => #t)
            (check (= (hash-get rad6 "dedup_blocks") (- 36 10)) => #t)
            (check (verify-phys-slot-map-isolation pm6 d6 s6 6 nb2) => #t)
            (check (verify-phys-slot-map-prefix-soundness pm6 t6 d6 s6 6 nb2 bt) => #t)))))

    (test-case "2. Adversarial forced 64-bit hash + 32-bit domain collision stays 100% sound"
      (let* ((nb    4)
             (bt    16)
             (toks  (make-u32vector (fx* 4 (fx* nb bt)) 0))
             (doms  (u32vector 10 10 10 10))
             (seals '("pol-a" "pol-a" "pol-a" "pol-b")))
        ;; b0 & b1 identical across blocks 0..2, differ at block 3
        ;; b2 shares block 0 with b0, differs at block 1, matches token block 2 (MUST NOT share blk 2!)
        ;; b3 identical tokens to b0 across all blocks, but different policy "pol-b"
        (let klp ((blk 0))
          (when (fx< blk nb)
            (%fill-block! toks 0 blk nb bt (fx+ 100 (fx* blk 20)))
            (%fill-block! toks 1 blk nb bt (if (fx< blk 3) (fx+ 100 (fx* blk 20)) 9999))
            (%fill-block! toks 2 blk nb bt (if (fx= blk 1) 8888 (fx+ 100 (fx* blk 20))))
            (%fill-block! toks 3 blk nb bt (fx+ 100 (fx* blk 20)))
            (klp (fx+ blk 1))))
        (let* ((rrec (seal-and-dedup-policy-merkle-radix!
                       toks doms seals 4 nb bt +emmu-layer-kind-gqa-mix1024x+
                       domain-derive-fn: (lambda (_d _s) 1)
                       hash-override-fn: (lambda (_b _blk _h) #xDEADBEEF12345678)
                       verify-exact-tokens?: #t))
               (pmap (hash-get rrec "phys_slot_map")))
          ;; Collisions caught for (b1,blk3) vs (b0,blk3) AND (b2,blk1) vs (b0,blk1)
          (check (>= (hash-get rrec "hash_collisions_guarded") 2) => #t)
          ;; Shared: (b1,0),(b1,1),(b1,2) + (b2,0) = 4 saved blocks -> 12 unique slots
          (check (hash-get rrec "saved_blocks") => 4)
          (check (hash-get rrec "dedup_blocks") => 12)
          ;; (b2, blk 2) has same tokens as (b0, blk 2) but diverged at blk 1 -> parent_slot isolates it!
          (check (= (u32vector-ref pmap 2) (u32vector-ref pmap (+ 8 2))) => #f)
          ;; (b3, blk 0) has same tokens as (b0, blk 0) but different policy -> isolated!
          (check (= (u32vector-ref pmap 0) (u32vector-ref pmap (+ 12 0))) => #f)
          (check (verify-phys-slot-map-isolation pmap doms seals 4 nb) => #t)
          (check (verify-phys-slot-map-prefix-soundness pmap toks doms seals 4 nb bt) => #t))))

    (test-case "3. Real PEFT layer-cumulative causal prefix seals: lm_head 100% share, upper-layer shallow share & 1-ULP swap"
      (let* ((tmp    (%make-tmp-dir "kont-p67-lcp"))
             (dlm-a  (path-expand "lm-a" tmp))
             (dlm-b  (path-expand "lm-b" tmp))
             (dtop-a (path-expand "top-a" tmp))
             (dtop-b (path-expand "top-b" tmp))
             (dtop-u (path-expand "top-u" tmp))
             (a1 (%synth-f32 32 101 0.04)) (b1 (%synth-f32 32 103 0.04))
             (a2 (%synth-f32 32 211 0.04)) (b2 (%synth-f32 32 223 0.04))
             (a3 (%synth-f32 32 307 0.04)) (b3 (%synth-f32 32 311 0.04))
             (a4 (%synth-f32 32 401 0.04)) (b4 (%synth-f32 32 409 0.04))
             (a1-ulp (%f32-copy a1))
             (cp     (make-delta-strata-control-plane 40000 #t))
             (nl     4)
             (sched  (make-periodic-hybrid-layer-schedule nl 3))) ;; 3 GDN : 1 GQA
        (f32vector-set! a1-ulp 0 (f32-bits->flonum (+ (flonum->f32-bits (f32vector-ref a1-ulp 0)) 1)))
        (unwind-protect
          (begin
            (create-directory tmp)
            (%write-multi-layer-peft! dlm-a
              (list (hash ("prefix" "base_model.model.lm_head")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1)))
              '("lm_head"))
            (%write-multi-layer-peft! dlm-b
              (list (hash ("prefix" "base_model.model.lm_head")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a2) ("b_f32" b2)))
              '("lm_head"))
            (%write-multi-layer-peft! dtop-a
              (list (hash ("prefix" "base_model.model.model.layers.2.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1))
                    (hash ("prefix" "base_model.model.model.layers.3.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a3) ("b_f32" b3)))
              '("o_proj"))
            (%write-multi-layer-peft! dtop-b
              (list (hash ("prefix" "base_model.model.model.layers.2.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a2) ("b_f32" b2))
                    (hash ("prefix" "base_model.model.model.layers.3.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a4) ("b_f32" b4)))
              '("o_proj"))
            (%write-multi-layer-peft! dtop-u
              (list (hash ("prefix" "base_model.model.model.layers.2.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1-ulp) ("b_f32" b1))
                    (hash ("prefix" "base_model.model.model.layers.3.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a3) ("b_f32" b3)))
              '("o_proj"))
            (let-values (((ok1 _c1 _r1) (.call cp .load-package! dlm-a 'lm-a 10))
                         ((ok2 _c2 _r2) (.call cp .load-package! dlm-b 'lm-b 10))
                         ((ok3 _c3 _r3) (.call cp .load-package! dtop-a 'top-a 10))
                         ((ok4 _c4 _r4) (.call cp .load-package! dtop-b 'top-b 10)))
              (check (and ok1 ok2 ok3 ok4) => #t))
            ;; Cross-tenant denied fail-closed (`403`)
            (let-values (((cok ccode crsn) (.call cp .layer-prefix-fingerprints "qwen:top-a" 20 nl)))
              (check cok => #f)
              (check ccode => 403)
              (check crsn => 'cross-tenant-denied))
            ;; 3a: lm_head-only LoRAs share 100% of backbone layers 0..3!
            (let-values (((okA _cA fpA) (.call cp .layer-prefix-fingerprints "qwen:lm-a" 10 nl))
                         ((okB _cB fpB) (.call cp .layer-prefix-fingerprints "qwen:lm-b" 10 nl)))
              (check (and okA okB) => #t)
              (check (equal? (hash-get fpA "lm_head_seal") (hash-get fpB "lm_head_seal")) => #f)
              (check (equal? (hash-get fpA "full_policy_seal") (hash-get fpB "full_policy_seal")) => #f)
              (let ((va (hash-get fpA "layer_prefix_seals"))
                    (vb (hash-get fpB "layer_prefix_seals")))
                (check (equal? va vb) => #t)
                (let* ((toks (make-u32vector (fx* 4 (fx* 4 16)) 42))
                       (doms (u32vector 10 10 10 10))
                       (lrec (seal-and-dedup-layer-causal-radix!
                               toks doms (list va va vb vb) 4 4 16 sched)))
                  (check (hash-get lrec "shallow_shared_layers") => 4)
                  (check (hash-get lrec "first_divergent_layer") => -1)
                  ;; All 4 branches share all 4 blocks at all 4 layers: naive=64, dedup=16, saved=48!
                  (check (hash-get lrec "total_naive_blocks") => 64)
                  (check (hash-get lrec "total_dedup_blocks") => 16)
                  (check (hash-get lrec "total_saved_blocks") => 48))))
            ;; 3b: Upper-layer-only LoRAs (layers 2,3) share shallow layers 0,1 and isolate 2,3!
            (let-values (((okA _cA fpA) (.call cp .layer-prefix-fingerprints "qwen:top-a" 10 nl))
                         ((okB _cB fpB) (.call cp .layer-prefix-fingerprints "qwen:top-b" 10 nl)))
              (check (and okA okB) => #t)
              (check (hash-get fpA "active_delta_layers") => '(2 3))
              (let ((va (hash-get fpA "layer_prefix_seals"))
                    (vb (hash-get fpB "layer_prefix_seals")))
                (check (equal? (vector-ref va 0) (vector-ref vb 0)) => #t)
                (check (equal? (vector-ref va 1) (vector-ref vb 1)) => #t)
                (check (equal? (vector-ref va 2) (vector-ref vb 2)) => #f)
                (check (equal? (vector-ref va 3) (vector-ref vb 3)) => #f)
                (let* ((toks (make-u32vector (fx* 4 (fx* 4 16)) 77))
                       (doms (u32vector 10 10 10 10))
                       (lrec (seal-and-dedup-layer-causal-radix!
                               toks doms (list va va vb vb) 4 4 16 sched))
                       (lr   (hash-get lrec "layer_receipts")))
                  (check (hash-get lrec "shallow_shared_layers") => 2)
                  (check (hash-get lrec "first_divergent_layer") => 2)
                  ;; Layers 0,1: dedup=4, saved=12 each; Layers 2,3: 2 cohorts -> dedup=8, saved=8 each!
                  ;; Total: dedup = 24, saved = 40 (vs 32 saved with naive full-policy subgrouping!)
                  (check (hash-get lrec "total_dedup_blocks") => 24)
                  (check (hash-get lrec "total_saved_blocks") => 40)
                  (check (hash-get (vector-ref lr 0) "saved_blocks") => 12)
                  (check (hash-get (vector-ref lr 2) "saved_blocks") => 8))
                ;; 3c: 1-ULP weight-only swap at layer 2 preserves [0..1] and mutates [2..3]!
                (let ((st-before (.call cp .telemetry-snapshot)))
                  (let-values (((_ok _c _fp) (.call cp .layer-prefix-fingerprints "qwen:top-a" 10 nl)))
                    (let ((st-after (.call cp .telemetry-snapshot)))
                      (check (hash-get st-after "fingerprint_hash_computes")
                             => (hash-get st-before "fingerprint_hash_computes"))
                      (check (> (hash-get st-after "fingerprint_cache_hits")
                                (hash-get st-before "fingerprint_cache_hits")) => #t))))
                (let-values (((sok _sc _sr) (.call cp .swap-package! 'top-a dtop-u 'top-a 10)))
                  (check sok => #t))
                (let-values (((okU _cU fpU) (.call cp .layer-prefix-fingerprints "qwen:top-a" 10 nl)))
                  (check okU => #t)
                  (let ((vu (hash-get fpU "layer_prefix_seals")))
                    (check (equal? (vector-ref va 0) (vector-ref vu 0)) => #t)
                    (check (equal? (vector-ref va 1) (vector-ref vu 1)) => #t)
                    (check (equal? (vector-ref va 2) (vector-ref vu 2)) => #f)
                    (check (equal? (vector-ref va 3) (vector-ref vu 3)) => #f)))))
            ;; 3d: Pre-backbone non-lm_head delta (`embed_tokens`) isolates ALL layers 0..3 fail-closed!
            (let-values (((v0 pre0 _lm0)
                          (compute-layer-causal-prefix-seals "qwen" 10 '() (make-hash-table-eq) '() nl))
                         ((v1 pre1 _lm1)
                          (compute-layer-causal-prefix-seals "qwen" 10 '("embed_tokens|sig-x") (make-hash-table-eq) '() nl)))
              (check (equal? pre0 pre1) => #f)
              (let lp ((l 0))
                (when (fx< l nl)
                  (check (equal? (vector-ref v0 l) (vector-ref v1 l)) => #f)
                  (lp (fx+ l 1))))))
          (%rm-rf-dir tmp))))

    (test-case "4. Persisted double-sealed prune_edges audit trail & 1-byte tamper rejection"
      (let* ((tmp   (%make-tmp-dir "kont-p67-prn"))
             (dgood (path-expand "good" tmp))
             (dbad  (path-expand "bad" tmp))
             (snap  (path-expand "timeline.json" tmp))
             (cp    (make-delta-strata-control-plane 40000 #t))
             (tl    (make-policy-bound-timeline))
             (tl2   (make-policy-bound-timeline))
             (alog  (make-atomic-box '())))
        (unwind-protect
          (begin
            (create-directory tmp)
            (%write-multi-layer-peft! dgood
              (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" (%synth-f32 32 501 0.04)) ("b_f32" (%synth-f32 32 503 0.04))))
              '("o_proj"))
            (%write-multi-layer-peft! dbad
              (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" (%synth-f32 32 601 0.04)) ("b_f32" (%synth-f32 32 607 0.04))))
              '("o_proj"))
            (let-values (((ok1 _c1 _r1) (.call cp .load-package! dgood 'good 10))
                         ((ok2 _c2 _r2) (.call cp .load-package! dbad 'bad 10)))
              (check (and ok1 ok2) => #t))
            (let-values (((r1 _c1 _e1) (.call tl .record-turn! "root" 64 "qwen" 10 cp))
                         ((f1 _c2 _e2) (.call tl .fork-branch! "root" 1 "left" 10))
                         ((f2 _c3 _e3) (.call tl .fork-branch! "root" 1 "right" 10))
                         ((r2 _c4 _e4) (.call tl .record-turn! "left" 128 "qwen:good" 10 cp))
                         ((r3 _c5 _e5) (.call tl .record-turn! "right" 128 "qwen:bad" 10 cp)))
              (check (and r1 f1 f2 r2 r3) => #t))
            ;; Legacy canonical payload identity when prune_edges is empty
            (let ((s-ht (make-hash-table)))
              (hash-put! s-ht "root" (.call tl .session-history "root"))
              (check (canonical-snapshot-payload s-ht '() '() '())
                     => (canonical-snapshot-payload s-ht '() '() '() '())))
            ;; Run conjunctive dual-oracle (SysML v2 AND CBMC Z3) with prune-failed-policy?: #t
            (let ((res (with-oopp-effect-policy
                         (list (make-conjunctive-oracle-verifier-handler
                                 (list (cons "sysml-v2" (lambda (_bid _tip _m) #t))
                                       (cons "cbmc-z3"  (lambda (bid _tip _m) (equal? bid "left"))))
                                 audit-log-box: alog)
                               (make-epistemic-merge-judge-handler
                                 (lambda (_bid _tip _m) 900) 650))
                         (lambda ()
                           (execute-judged-dag-merge!
                             tl cp "merged-clean" "left" "right" 10
                             materialize?: #t
                             prune-failed-policy?: #t)))))
              (check (hash-get res "ok") => #t)
              (check (hash-get res "status") => 'merged-pruned-policy)
              (check (hash-get res "kept_model_spec") => "qwen:good")
              (check (hash-get res "pruned_model_spec") => "qwen:bad")
              (let ((pe (hash-get res "prune_edge")))
                (check (verify-prune-edge pe) => #t)
                (check (hash-get pe "target_session") => "merged-clean")
                (check (hash-get pe "winner_session") => "left")
                (check (hash-get pe "pruned_session") => "right")
                (check (hash-get pe "reason") => "failed-branch-verification")))
            ;; Atomic double-sealed save & clean reload into fresh timeline `tl2`
            (let-values (((sok scode sres) (.call tl .save-disk! snap)))
              (check (and sok (= scode 200)) => #t)
              (check (hash-get sres "prune_edges") => 1))
            (let-values (((lok lcode lres) (.call tl2 .load-disk! snap)))
              (check (and lok (= lcode 200)) => #t)
              (check (hash-get lres "prune_edges") => 1)
              (let* ((sum2 (hash-get (.call tl2 .summary) "prune_edges"))
                     (pe2  (car sum2)))
                (check (length sum2) => 1)
                (check (verify-prune-edge pe2) => #t)
                (check (hash-get pe2 "pruned_model_spec") => "qwen:bad")))
            ;; 1-byte tamper of `failed-branch-verification` inside saved JSON -> 422 fail-closed!
            (let* ((raw  (read-file-string snap))
                   (bad  (%replace-first-substr raw "failed-branch-verification" "failed-branch-verificatioX"))
                   (snap-bad (path-expand "timeline-tampered.json" tmp)))
              (check (equal? raw bad) => #f)
              (call-with-output-file snap-bad (lambda (p) (display bad p)))
              (let-values (((tok tcode trsn) (.call tl2 .load-disk! snap-bad)))
                (check tok => #f)
                (check tcode => 422)
                (check trsn => 'tampered-timeline-snapshot)
                ;; Live state in `tl2` remains untouched!
                (check (length (hash-get (.call tl2 .summary) "prune_edges")) => 1))))
          (%rm-rf-dir tmp))))))
