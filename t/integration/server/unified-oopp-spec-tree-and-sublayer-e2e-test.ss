;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 68 End-to-End Integration Suite (`unified-oopp-spec-tree-and-sublayer-e2e-test.ss`):
;;;   1. Unified `'emmu/select-kv-tier` & `'emmu/migrate-block-tiers` effect namespace
;;;      + live `REQ-EMMU-57` OS VM pressure oracle (`os-avail-pct->emmu-pressure` &
;;;      `make-os-vm-pressure-kv-tier-handler`: antitone `40% -> 20% -> 10% -> 5%`
;;;      quad-tier selection + automatic `quant-recovery` LoRA co-dispatch).
;;;   2. Sub-layer pre-KV vs post-KV (`o_proj`/`MLP`) causal prefix sharing
;;;      (`delta-strata-fingerprint.ss` + `compute-sublayer-causal-prefix-seals` +
;;;       `.layer-prefix-fingerprints ... sublayer-kv-split?: #t`) AND
;;;      partition-equivalence radix reuse (`reuse-by-partition?: #t` cutting
;;;      `c11_seal_calls` from `8` to `2` on 8-layer `3 GDN : 1 GQA` with honest
;;;      `hashes_layer_exact = #f` and bit-identical `phys_slot_map`).
;;;   3. Live `ADR-0106` x `REQ-EMMU-57` `ATTN-2` Euler-tour DFS-interval equivalence
;;;      across branching `K=9` draft tree (`81` pairs, `mask_matrix_bytes = 0`),
;;;      2-bit Dusa mutual-exclusion blocking, plus `K=1` & `K=16` boundaries.
;;;   4. Real C11 `ADR-0106` policy-sealed `Q8_0` ARM64 I8MM `8x2` GDN speculative tree
;;;      execution (`execute-policy-sealed-gdn-q8-spec-tree!`):
;;;      - Forced `u32` domain collision rejected with `403` (`u32_domain_collided = #t`),
;;;        leaving `state-i8-u8` & `state-scales` literally bit-identical (`0-ULP`).
;;;      - SSE disconnect / abort (`commit?: #f`) runs readonly draft eval with
;;;        `committed_len = 0` and `0-ULP` state preservation.
;;;      - Verified live commit (`commit?: #t`) commits exact winning path (`accept_len = 4`).
;;;   5. Cross-tenant prune guard on `execute-judged-dag-merge!` (`prune-failed-policy?: #t`):
;;;      both `materialize?: #f` and `materialize?: #t` reject cross-tenant tips and
;;;      mismatched `req-domain` with `403 'cross-tenant-prune-denied` & zero leaked `prune_edges`.

(import :std/test
        :std/os/pid
        :clan/poo/object
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/delta-strata-fingerprint
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/runtime/residency/policy-spec-tree-bridge
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-bridge/bridge
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/effects
        :std/sync/atomic)

(export unified-oopp-spec-tree-and-sublayer-e2e-test)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%u8-copy a)
  (let* ((n (u8vector-length a)) (c (make-u8vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! c i (u8vector-ref a i))
        (lp (fx+ i 1))))
    c))

(def (%f32-copy a)
  (let* ((n (f32vector-length a)) (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! c i (f32vector-ref a i))
        (lp (fx+ i 1))))
    c))

(def (%u8-eq? a b)
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-eq? a b)
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%u32-eq? a b)
  (let ((n (u32vector-length a)))
    (and (fx= n (u32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((= (u32vector-ref a i) (u32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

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

(def (%fill-block! tok-ids b blk nb bt base-val)
  (let ((off (fx+ (fx* b (fx* nb bt)) (fx* blk bt))))
    (let lp ((i 0))
      (when (fx< i bt)
        (u32vector-set! tok-ids (fx+ off i) (fx+ base-val i))
        (lp (fx+ i 1))))))

(def unified-oopp-spec-tree-and-sublayer-e2e-test
  (test-suite "Phase 68: Unified OOPP/EMMU Effects, Sub-Layer Causal Seals & ADR-0106 x ATTN-2 Bridge"

    (test-case "1. Unified 'emmu/* effect tags & REQ-EMMU-57 OS VM pressure quad-tier oracle"
      ;; Canonical symbols live strictly under `'emmu/*` (zero legacy attention/* leakage)
      (check +emmu-effect-select-kv-tier+ => 'emmu/select-kv-tier)
      (check +emmu-effect-migrate-block-tiers+ => 'emmu/migrate-block-tiers)
      (check (car (make-pressure-adaptive-kv-backend-handler)) => 'emmu/select-kv-tier)
      (check (car (make-fixed-kv-backend-handler 'fp32-batched-super32)) => 'emmu/select-kv-tier)
      ;; Exact boundary classification + exhaustive antitonicity on 0..100%
      (check (os-avail-pct->emmu-pressure 40) => 0)
      (check (os-avail-pct->emmu-pressure 25) => 0)
      (check (os-avail-pct->emmu-pressure 24) => 1)
      (check (os-avail-pct->emmu-pressure 15) => 1)
      (check (os-avail-pct->emmu-pressure 14) => 2)
      (check (os-avail-pct->emmu-pressure 8)  => 2)
      (check (os-avail-pct->emmu-pressure 7)  => 3)
      (check (os-avail-pct->emmu-pressure 0)  => 3)
      ;; Custom extreme threshold clamped cleanly to [0, 15]
      (check (os-avail-pct->emmu-pressure 11 extreme-pct: 12) => 3)
      (check (os-avail-pct->emmu-pressure 12 extreme-pct: 12) => 2)
      (check (os-avail-pct->emmu-pressure 15 extreme-pct: 99) => 1)
      (let lp ((p 0))
        (when (fx< p 100)
          (check (>= (os-avail-pct->emmu-pressure p)
                     (os-avail-pct->emmu-pressure (fx+ p 1)))
                 => #t)
          (lp (fx+ p 1))))
      ;; Live SRFI-226 algebraic effect dispatch via dynamic OS VM sample thunk
      (let* ((avail-b (make-atomic-box 40))
             (all-tiers '(fp32-batched-super32 fp16-kv-2d-super32
                          int8-i8mm-kv-2d-super32 mixed-q8-q4-kv-2d-super32))
             (hdl (make-os-vm-pressure-kv-tier-handler
                    (lambda () (atomic-box-ref avail-b))
                    recovery-delta-ids-fp16: '(rec-fp16)
                    recovery-delta-ids-int8: '(rec-int8)
                    recovery-delta-ids-mixed-q4: '(rec-mq4)))
             (probe (lambda (pct)
                      (atomic-box-set! avail-b pct)
                      (with-oopp-effect-policy
                        (list hdl)
                        (lambda () (perform! 'emmu/select-kv-tier (list 0 all-tiers)))))))
        (check (probe 40) => '(fp32-batched-super32 ()))
        (check (probe 20) => '(fp16-kv-2d-super32 (rec-fp16)))
        (check (probe 10) => '(int8-i8mm-kv-2d-super32 (rec-int8)))
        (check (probe 5)  => '(mixed-q8-q4-kv-2d-super32 (rec-mq4)))))

    (test-case "2. Sub-layer pre-KV vs post-KV causal sharing & partition-equivalence radix reuse"
      ;; Fail-closed target classification
      (check (post-kv-delta-target? 'gate_proj) => #t)
      (check (post-kv-delta-target? 'down_proj) => #t)
      (check (post-kv-delta-target? 'o_proj) => #t)
      (check (post-kv-delta-target? 'out_proj) => #t)
      (check (post-kv-delta-target? 'q_proj) => #f)
      (check (post-kv-delta-target? 'k_proj) => #f)
      (check (post-kv-delta-target? 'custom_unknown_proj) => #f)

      (let* ((tmp   (%make-tmp-dir "kont-p68-sub"))
             (dmlp2 (path-expand "mlp2" tmp))
             (dmlp3 (path-expand "mlp3" tmp))
             (dq2   (path-expand "q2" tmp))
             (dlm1  (path-expand "lm1" tmp))
             (dlm2  (path-expand "lm2" tmp))
             (cp    (make-delta-strata-control-plane 40000 #t))
             (a1 (%synth-f32 32 11 0.04)) (b1 (%synth-f32 32 13 0.04))
             (a2 (%synth-f32 32 17 0.04)) (b2 (%synth-f32 32 19 0.04))
             (nb 4) (bt 4)
             (toks (make-u32vector (fx* 2 (fx* nb bt)) 0))
             (doms (u32vector 10 10)))
        (let klp ((blk 0))
          (when (fx< blk nb)
            (%fill-block! toks 0 blk nb bt (fx+ 500 (fx* blk 10)))
            (%fill-block! toks 1 blk nb bt (if (fx< blk 3) (fx+ 500 (fx* blk 10)) 9999))
            (klp (fx+ blk 1))))
        (unwind-protect
          (begin
            (create-directory tmp)
            (write-peft-adapter-package! dmlp2
              (list (hash ("prefix" "base_model.model.model.layers.2.mlp.gate_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("gate_proj"))
            (write-peft-adapter-package! dmlp3
              (list (hash ("prefix" "base_model.model.model.layers.3.mlp.down_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("down_proj"))
            (write-peft-adapter-package! dq2
              (list (hash ("prefix" "base_model.model.model.layers.2.self_attn.q_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("q_proj"))
            (write-peft-adapter-package! dlm1
              (list (hash ("prefix" "base_model.model.lm_head")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("lm_head"))
            (write-peft-adapter-package! dlm2
              (list (hash ("prefix" "base_model.model.lm_head")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a2) ("b_f32" b2)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("lm_head"))
            (let-values (((o1 _c1 _r1) (.call cp .load-package! dmlp2 'mlp2 10))
                         ((o2 _c2 _r2) (.call cp .load-package! dmlp3 'mlp3 10))
                         ((o3 _c3 _r3) (.call cp .load-package! dq2   'q2   10))
                         ((o4 _c4 _r4) (.call cp .load-package! dlm1  'lm1  10))
                         ((o5 _c5 _r5) (.call cp .load-package! dlm2  'lm2  10)))
              (check (and o1 o2 o3 o4 o5) => #t))
            (let ((sched4 (make-periodic-hybrid-layer-schedule 4 3)))
              ;; Whole-layer conservative mode on layer-2 MLP: shares only layers 0..1
              (let-values (((_a _ca f-base-w) (.call cp .layer-prefix-fingerprints "qwen" 10 4))
                           ((_b _cb f-mlp2-w) (.call cp .layer-prefix-fingerprints "qwen:mlp2" 10 4)))
                (let ((rw (seal-and-dedup-layer-causal-radix!
                            toks doms
                            (list (hash-get f-base-w "layer_prefix_seals")
                                  (hash-get f-mlp2-w "layer_prefix_seals"))
                            2 nb bt sched4)))
                  (check (hash-get rw "shallow_shared_layers") => 2)
                  (check (hash-get rw "first_divergent_layer") => 2)))
              ;; Sub-layer mode on layer-2 MLP: shares layers 0, 1, AND 2 (diverges only at 3!)
              (let-values (((_a _ca f-base) (.call cp .layer-prefix-fingerprints "qwen" 10 4 sublayer-kv-split?: #t))
                           ((_b _cb f-mlp2) (.call cp .layer-prefix-fingerprints "qwen:mlp2" 10 4 sublayer-kv-split?: #t))
                           ((_c _cc f-mlp3) (.call cp .layer-prefix-fingerprints "qwen:mlp3" 10 4 sublayer-kv-split?: #t))
                           ((_d _cd f-q2)   (.call cp .layer-prefix-fingerprints "qwen:q2"   10 4 sublayer-kv-split?: #t)))
                (check (hash-get f-mlp2 "sublayer_kv_split") => #t)
                (check (hash-get f-mlp2 "active_pre_kv_layers") => '())
                (check (hash-get f-mlp2 "active_post_kv_layers") => '(2))
                ;; Layer-2 KV seal matches base, while layer-2 exit seal diverges!
                (check (equal? (vector-ref (hash-get f-base "layer_prefix_seals") 2)
                               (vector-ref (hash-get f-mlp2 "layer_prefix_seals") 2)) => #t)
                (check (equal? (vector-ref (hash-get f-base "layer_exit_seals") 2)
                               (vector-ref (hash-get f-mlp2 "layer_exit_seals") 2)) => #f)
                (let ((rs (seal-and-dedup-layer-causal-radix!
                            toks doms
                            (list (hash-get f-base "layer_prefix_seals")
                                  (hash-get f-mlp2 "layer_prefix_seals"))
                            2 nb bt sched4)))
                  (check (hash-get rs "shallow_shared_layers") => 3)
                  (check (hash-get rs "first_divergent_layer") => 3))
                ;; Final-layer (L=3) post-KV MLP shares 100% (4/4) of backbone KV!
                (let ((r3 (seal-and-dedup-layer-causal-radix!
                            toks doms
                            (list (hash-get f-base "layer_prefix_seals")
                                  (hash-get f-mlp3 "layer_prefix_seals"))
                            2 nb bt sched4)))
                  (check (hash-get r3 "shallow_shared_layers") => 4)
                  (check (hash-get r3 "first_divergent_layer") => -1)
                  (check (equal? (vector-ref (hash-get f-base "layer_exit_seals") 3)
                                 (vector-ref (hash-get f-mlp3 "layer_exit_seals") 3)) => #f))
                ;; Pre-KV q_proj at layer 2 still isolates layer 2 immediately!
                (let ((rq (seal-and-dedup-layer-causal-radix!
                            toks doms
                            (list (hash-get f-base "layer_prefix_seals")
                                  (hash-get f-q2   "layer_prefix_seals"))
                            2 nb bt sched4)))
                  (check (hash-get rq "shallow_shared_layers") => 2)
                  (check (hash-get rq "first_divergent_layer") => 2))))
            ;; Partition-equivalence radix reuse on 8-layer `3 GDN : 1 GQA` hybrid:
            ;; cuts C11 calls from 8 -> 2 (1 GDN + 1 GQA) with bit-identical phys_slot_map!
            (let ((sched8 (make-periodic-hybrid-layer-schedule 8 3)))
              (let-values (((_e _ce fl1) (.call cp .layer-prefix-fingerprints "qwen:lm1" 10 8))
                           ((_f _cf fl2) (.call cp .layer-prefix-fingerprints "qwen:lm2" 10 8)))
                (let* ((seals8 (list (hash-get fl1 "layer_prefix_seals")
                                     (hash-get fl2 "layer_prefix_seals")))
                       (rexact (seal-and-dedup-layer-causal-radix!
                                 toks doms seals8 2 nb bt sched8))
                       (rfast  (seal-and-dedup-layer-causal-radix!
                                 toks doms seals8 2 nb bt sched8 reuse-by-partition?: #t)))
                  (check (hash-get rexact "c11_seal_calls") => 8)
                  (check (hash-get rexact "hashes_layer_exact") => #t)
                  (check (hash-get rfast "c11_seal_calls") => 2)
                  (check (hash-get rfast "cache_reused_layers") => 6)
                  (check (hash-get rfast "hashes_layer_exact") => #f)
                  (check (hash-get rfast "total_saved_blocks") => (hash-get rexact "total_saved_blocks"))
                  (check (hash-get rfast "total_dedup_blocks") => (hash-get rexact "total_dedup_blocks"))
                  (let lp ((l 0))
                    (when (fx< l 8)
                      (check (%u32-eq?
                               (hash-get (vector-ref (hash-get rexact "layer_receipts") l) "phys_slot_map")
                               (hash-get (vector-ref (hash-get rfast  "layer_receipts") l) "phys_slot_map"))
                             => #t)
                      (lp (fx+ l 1))))
                  ;; Fail-closed: reuse-by-partition requires exact token verification
                  (check (%raises?
                           (lambda ()
                             (seal-and-dedup-layer-causal-radix!
                               toks doms seals8 2 nb bt sched8
                               verify-exact-tokens?: #f reuse-by-partition?: #t)))
                         => #t)))))
          (%rm-rf-dir tmp))))

    (test-case "3. ADR-0106 x REQ-EMMU-57 ATTN-2 Euler-tour DFS interval equivalence & Dusa mutex"
      ;; Branching K=9 tree: 0->{1,2}, 1->{3,4}, 2->{5}, 3->{6}, 5->{7}, 6->{8}
      (let* ((par  (u32vector 0 0 0 1 1 2 3 5 6))
             (topo (make-spec-tree-topology-from-parents par))
             (eq0  (verify-spec-tree-attn2-equivalence topo))
             (din  (hash-get eq0 "dfs_in"))
             (dout (hash-get eq0 "dfs_out")))
        (check (hash-get eq0 "ok") => #t)
        (check (hash-get eq0 "pairs_checked") => 81)
        (check (hash-get eq0 "mismatches") => 0)
        (check (hash-get eq0 "mask_matrix_bytes") => 0)
        (check (u32vector-ref din 0) => 0)
        (check (u32vector-ref dout 0) => 8)
        ;; With 2-bit Dusa mutual-exclusion masks: blocks conflicting ancestors cleanly
        (let* ((dusa (u8vector 0 1 2 1 2 2 3 1 0))
               (eqd  (verify-spec-tree-attn2-equivalence topo dusa-masks: dusa)))
          (check (hash-get eqd "ok") => #t)
          (check (hash-get eqd "mismatches") => 0)
          (check (> (hash-get eqd "dusa_blocked_pairs") 0) => #t)
          ;; Node 3 (dusa=1) is a child of node 1 (dusa=1) -> Dusa mutex blocks visibility!
          (check (intensional-token-visible?
                   (u32vector-ref din 3) (u32vector-ref dout 3) 1
                   (u32vector-ref din 1) (u32vector-ref dout 1) 1)
                 => #f)
          ;; Node 8 (dusa=0) sees ancestor node 1 (dusa=1) -> allowed!
          (check (intensional-token-visible?
                   (u32vector-ref din 8) (u32vector-ref dout 8) 0
                   (u32vector-ref din 1) (u32vector-ref dout 1) 1)
                 => #t))
        ;; Boundary topologies K=1 and K=16
        (check (hash-get (verify-spec-tree-attn2-equivalence (make-linear-spec-tree-topology 1)) "ok") => #t)
        (check (hash-get (verify-spec-tree-attn2-equivalence (make-linear-spec-tree-topology 16)) "ok") => #t)
        ;; Invalid 2-bit Dusa mask (`4`) rejected fail-closed
        (check (%raises?
                 (lambda ()
                   (verify-spec-tree-attn2-equivalence topo dusa-masks: (u8vector 0 0 0 0 4 0 0 0 0))))
               => #t)))

    (test-case "4. Real C11 ADR-0106 policy-sealed Q8_0 I8MM GDN spec-tree: collision guard & SSE 0-ULP abort"
      (let* ((nh 4) (K 8) (dk 16) (dv 16)
             (par   (u32vector 0 0 0 1 2 1 3 4))
             (topo  (make-spec-tree-topology-from-parents par))
             (draft (u32vector 99 10 20 30 40 50 60 70))
             (tgt   (u32vector 10 30 99 60 99 99 888 99))
             (s-sz  (fx* nh (fx* dv dk)))
             (sc-sz (fx* nh dv))
             (q-sz  (fx* nh (fx* K dk)))
             (v-sz  (fx* nh (fx* K dv)))
             (ab-sz (fx* nh K))
             (sf32  (%synth-f32 s-sz 101 0.15))
             (si8   (make-u8vector s-sz 0))
             (ssc   (make-f32vector sc-sz 0.0))
             (q     (%synth-f32 q-sz 202 0.12))
             (k     (%synth-f32 q-sz 303 0.10))
             (v     (%synth-f32 v-sz 404 0.18))
             (al    (make-f32vector ab-sz 0.90))
             (be    (make-f32vector ab-sz 0.25))
             (out-r (make-f32vector v-sz 0.0))
             (out-c (make-f32vector v-sz 0.0))
             (pool  (create-worker-slab-pool 4)))
        (quantize-emmu-gdn-q8-state! sf32 nh dv dk si8 ssc)
        (let ((snap-i8 (%u8-copy si8))
              (snap-sc (%f32-copy ssc)))
          ;; (a) Zero domain rejected with 400
          (let ((rz (execute-policy-sealed-gdn-q8-spec-tree!
                      topo draft tgt nh dk dv si8 ssc q k v al be out-r pool
                      0 "seal-a" 10 "seal-a")))
            (check (hash-get rz "ok") => #f)
            (check (hash-get rz "code") => 400))
          ;; (b) Adversarial forced u32 domain collision (`1 == 1`) with distinct LoRA policy seals -> 403!
          (let ((rc (execute-policy-sealed-gdn-q8-spec-tree!
                      topo draft tgt nh dk dv si8 ssc q k v al be out-r pool
                      10 "seal-legal-v1" 10 "seal-legal-v2"
                      domain-derive-fn: (lambda (_d _s) 1))))
            (check (hash-get rc "ok") => #f)
            (check (hash-get rc "code") => 403)
            (check (hash-get rc "status") => 'policy-or-tenant-mismatch)
            (check (hash-get rc "u32_domain_collided") => #t)
            (check (hash-get rc "state_mutated") => #f)
            (check (%u8-eq? si8 snap-i8) => #t)
            (check (%f32-eq? ssc snap-sc) => #t))
          ;; (c) SSE disconnect / abort (`commit?: #f`): real C11 readonly eval, 0-ULP state preserved!
          (let ((ra (execute-policy-sealed-gdn-q8-spec-tree!
                      topo draft tgt nh dk dv si8 ssc q k v al be out-r pool
                      10 "seal-legal-v1" 10 "seal-legal-v1"
                      commit?: #f verify-attn2?: #t)))
            (check (hash-get ra "ok") => #t)
            (check (hash-get ra "status") => 'readonly-aborted)
            (check (hash-get ra "accept_len") => 4)
            (check (hash-get ra "bonus_tok") => 888)
            (check (hash-get ra "committed_len") => 0)
            (check (hash-get ra "state_mutated") => #f)
            (check (hash-get (hash-get ra "attn2_equiv") "ok") => #t)
            (check (%u8-eq? si8 snap-i8) => #t)
            (check (%f32-eq? ssc snap-sc) => #t))
          ;; (d) Live verified commit (`commit?: #t`): advances along 0 -> 1 -> 3 -> 6
          (let ((rk (execute-policy-sealed-gdn-q8-spec-tree!
                      topo draft tgt nh dk dv si8 ssc q k v al be out-c pool
                      10 "seal-legal-v1" 10 "seal-legal-v1"
                      commit?: #t verify-attn2?: #t)))
            (check (hash-get rk "ok") => #t)
            (check (hash-get rk "status") => 'committed)
            (check (hash-get rk "accept_len") => 4)
            (check (hash-get rk "committed_len") => 4)
            (check (hash-get rk "state_mutated") => #t)
            (check (%f32-eq? out-r out-c) => #t)
            (check (and (%u8-eq? si8 snap-i8) (%f32-eq? ssc snap-sc)) => #f)))))

    (test-case "5. Fail-closed 403 cross-tenant prune guard (both materialize?: #f and #t)"
      (let* ((cp  (make-delta-strata-control-plane 40000 #t))
             (tl  (make-policy-bound-timeline))
             (ver (make-conjunctive-oracle-verifier-handler
                    (list (cons "only-left" (lambda (bid _tip _m) (string=? bid "t10-ok")))))))
        (let-values (((r1 _c1 _e1) (.call tl .record-turn! "t10-ok"   32 "qwen" 10 cp))
                     ((r2 _c2 _e2) (.call tl .record-turn! "t10-fail" 32 "qwen" 10 cp))
                     ((r3 _c3 _e3) (.call tl .record-turn! "t20-fail" 32 "qwen" 20 cp)))
          (check (and r1 r2 r3) => #t))
        ;; Cross-tenant failed branch (tenant 10 vs tenant 20) under materialize?: #f -> 403!
        (let ((r-nomat (with-oopp-effect-policy
                         (list ver)
                         (lambda ()
                           (execute-judged-dag-merge!
                             tl cp "merged-bad-1" "t10-ok" "t20-fail" 10
                             materialize?: #f prune-failed-policy?: #t)))))
          (check (hash-get r-nomat "ok") => #f)
          (check (hash-get r-nomat "code") => 403)
          (check (hash-get r-nomat "status") => 'cross-tenant-prune-denied)
          (check (length (hash-get (.call tl .summary) "prune_edges")) => 0))
        ;; Cross-tenant failed branch under materialize?: #t -> 403 & zero fork/prune mutation!
        (let ((r-mat (with-oopp-effect-policy
                       (list ver)
                       (lambda ()
                         (execute-judged-dag-merge!
                           tl cp "merged-bad-2" "t10-ok" "t20-fail" 10
                           materialize?: #t prune-failed-policy?: #t)))))
          (check (hash-get r-mat "ok") => #f)
          (check (hash-get r-mat "code") => 403)
          (check (hash-get r-mat "status") => 'cross-tenant-prune-denied)
          (check (length (hash-get (.call tl .summary) "prune_edges")) => 0))
        ;; Wrong caller req-domain=99 over same-tenant 10 tips -> 403!
        (let ((r-caller (with-oopp-effect-policy
                          (list ver)
                          (lambda ()
                            (execute-judged-dag-merge!
                              tl cp "merged-bad-3" "t10-ok" "t10-fail" 99
                              materialize?: #f prune-failed-policy?: #t)))))
          (check (hash-get r-caller "ok") => #f)
          (check (hash-get r-caller "code") => 403)
          (check (hash-get r-caller "status") => 'cross-tenant-prune-denied)
          (check (length (hash-get (.call tl .summary) "prune_edges")) => 0))
        ;; Legitimate same-tenant 10 prune under materialize?: #f -> 200 & 1 signed prune_edge!
        (let ((r-ok (with-oopp-effect-policy
                      (list ver)
                      (lambda ()
                        (execute-judged-dag-merge!
                          tl cp "merged-ok" "t10-ok" "t10-fail" 10
                          materialize?: #f prune-failed-policy?: #t)))))
          (check (hash-get r-ok "ok") => #t)
          (check (hash-get r-ok "code") => 200)
          (check (hash-get r-ok "status") => 'merged-pruned-policy)
          (check (length (hash-get (.call tl .summary) "prune_edges")) => 1))))))
