;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Suite for Down-Dispatched `(emmu-kv +dual-view-isolation)`
;;; + `(oopp +prefill +block-isolated-attention)` Features (via `prefix-in`) and
;;; `Router.causal-clause-bitplane-governor` (`< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@ .call .o .mix)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/types emuu-kv-t.)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/objects emuu-kv-f.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/types oopp-t.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/interface oopp-mod.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/prefill/types oopp-pf-t.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/prefill/prefill oopp-prefill.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/prefill/objects oopp-pf-f.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/types oopp-at-t.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/objects oopp-at-f.)
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/types
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/objects
        :tao3k/kontinuum/router/causal-clause-bitplane-governor/interface)

(export router-causal-clause-bitplane-governor-pbt-test)

(def (%mk-peer-endpoint tenant-id domain-u64 bpb)
  (let* ((arena (emmu-arena-create 64 bpb))
         (pool  (emuu-canonical-pool-create))
         (wn    (make-weave-worker-node
                  'weave-peer-alpha tenant-id domain-u64 'hybrid-ssm-moe 1
                  '() '() '#() (make-u64vector 4 0) 0 8 #t)))
    (make-weave-peer-handoff-endpoint wn arena pool #f #f #f #f)))

(def (%fill-seq-blocks! arena seq nblks bpb)
  (let lp ((b 0))
    (when (fx< b nblks)
      (when (fx<= (emmu-seq-block-count seq) b)
        (emmu-seq-append-new-block! seq))
      (let ((bid (emmu-seq-ensure-writable-block! seq b))
            (buf (make-u8vector bpb 0)))
        (let wlp ((w 0))
          (when (fx< (fx* w 4) bpb)
            (let ((off (fx* w 4)))
              (u8vector-set! buf off         (fxand (fx+ b w) #x3F))
              (u8vector-set! buf (fx+ off 1) #x01)
              (u8vector-set! buf (fx+ off 2) (fxior #x80 (fxand (fx+ b w) #x1F)))
              (u8vector-set! buf (fx+ off 3) #x3F))
            (wlp (fx+ w 1))))
        (emmu-slab-write-bytes! arena bid buf 0 bpb))
      (lp (fx+ b 1)))))

(def (%make-c3-and-5obl)
  (values
    (leanpoo-make-c3-graph
      '(("RouterQuiescentSuperwaveProto."
         "ShannonSourceChannelContractMixin."
         "ThermodynamicContinuumMixin."
         "EpistemicEnvelopeContractMixin.")
        ("ShannonSourceChannelContractMixin.")
        ("ThermodynamicContinuumMixin.")
        ("EpistemicEnvelopeContractMixin.")))
    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))

(def router-causal-clause-bitplane-governor-pbt-test
  (test-suite "Down-Dispatched (emmu-kv +dual-view-isolation) & (oopp +prefill +block-isolated-attention) via prefix-in + Router.causal-clause-bitplane-governor"

    (test-case "CCB-0: Top-level Runtime.oopp (+prefill +block-isolated-attention), (emmu-kv +dual-view-isolation), ScopeTypes & 1/5 LeanPoo recert"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            ;; 1. Validate top-level `Runtime.oopp` (`OoppScopeType`) + `(+prefill)` + `(+block-isolated-attention)`
            (let ((oopp-exports (.@ (.@ oopp-mod.Oopp core) exports))
                  (pf-refined   (oopp-pf-f.EnableOoppPrefillFeature (.o)))
                  (at-refined   (oopp-at-f.EnableOoppBlockIsolatedAttention (.o)))
                  (emuu-refined (emuu-kv-f.EnableEmmuKvDualViewIsolation (.o))))
              (check (element? oopp-t.OoppScopeType oopp-exports) => #t)
              (check (element? oopp-pf-t.OoppPrefillFeatureContract pf-refined) => #t)
              (check (element? oopp-at-t.OoppBlockIsolatedAttentionFeatureContract at-refined) => #t)
              (check (element? emuu-kv-t.EmmuKvDualViewIsolationFeatureContract emuu-refined) => #t)
              (check (shannon-source-channel-contract-valid? emuu-kv.DualViewIsolationProto.) => #t)
              (check (shannon-source-channel-contract-valid? oopp-prefill.PrefillProto.) => #t)
              (check (shannon-source-channel-contract-valid? oopp-attn.BlockIsolatedAttentionProto.) => #t)
              (check (engine-contract-admissible? emuu-kv.DualViewIsolationProto. 'pbt) => #t)
              (check (engine-contract-admissible? oopp-prefill.PrefillProto. 'pbt) => #t)
              (check (engine-contract-admissible? oopp-attn.BlockIsolatedAttentionProto. 'pbt) => #t))
            ;; 2. Validate `RouterCausalClauseBitplaneGovernorScopeType` & `1/5` selective recertification
            (let ((exports (.@ (.@ CausalClauseBitplaneGovernor core) exports)))
              (check (element? RouterCausalClauseBitplaneGovernorScopeType exports) => #t)
              (check (eq? (.@ (validate RouterCausalClauseBitplaneGovernorScopeType exports)
                              RouterCausalClauseBitplaneGovernorProto.)
                          RouterCausalClauseBitplaneGovernorProto.) => #t)
              (check (engine-contract-admissible?
                       RouterCausalClauseBitplaneGovernorProto. 'pbt) => #t))
            (let-values (((_c3 obl5) (%make-c3-and-5obl)))
              (let ((ok-res  (router-recertify-causal-clause-bitplane-policy!
                               obl5 new-cegar-margin-bp: 24000 new-min-counter-samples: 2 new-tau-cert-mnats: 90))
                    (bad-res (router-recertify-causal-clause-bitplane-policy!
                               obl5 new-cegar-margin-bp: 12000 new-min-counter-samples: 2 new-tau-cert-mnats: 90)))
                (check (cdr (assq 'admitted? ok-res)) => #t)
                (check (cdr (assq 'pending-mask ok-res)) => #b00100)
                (check (cdr (assq 'recertified-mask ok-res)) => #b11111)
                (check (cdr (assq 'cached-untouched-obligations ok-res)) => 4)
                (check (cdr (assq 'admitted? bad-res)) => #f)))))))

    (test-case "CCB-1: exact-lossless firewall vs certified-shortcircuit causal-clause fold, OOPP (+prefill) waves & 4-tier wire dominance"
      (reset-router-causal-clause-bitplane-governor-metrics!)
      (let* ((bpb 256)
             (s-arena (emmu-arena-create 64 bpb))
             (ep      (%mk-peer-endpoint "tenant-alpha" 77 bpb))
             (p-pool  (weave-peer-handoff-endpoint-canonical-pool ep))
             (seq-ll  (emmu-seq-create s-arena 16))
             (_fill-a (%fill-seq-blocks! s-arena seq-ll 7 bpb))
             (rc-ll   (router-execute-causal-clause-filtered-cut!
                        s-arena seq-ll ep
                        weave-tenant-id: "tenant-alpha" weave-domain-u64: 77
                        thinking-mode: 'exact-lossless
                        tokens-per-block: 4 prompt-tokens: 4 isolated-fact-block-lens: '(4 4)
                        dead-branch-tokens: 4 live-think-tokens: 8 answer-tokens: 4
                        min-think-budget: 2 goal-certified-at-step: 3)))
        (check (router-causal-clause-cut-receipt-admitted? rc-ll) => #t)
        (check (router-causal-clause-cut-receipt-exact-lossless-preserved? rc-ll) => #t)
        (check (router-causal-clause-cut-receipt-think-tokens-emitted rc-ll) => 8)
        (let* ((seq-cs (emmu-seq-create s-arena 16))
               (_fill  (%fill-seq-blocks! s-arena seq-cs 7 bpb))
               (mf-cs  (attach-edvm-manifold! seq-cs (create-edvm-seq-manifold 64 2)))
               (mbank  (create-intent-moe-bank 2 6 base-core-cap: 2 cap-per-layer: 5))
               (_bindm (edvm-manifold-set-moe-residency-bank! mf-cs mbank))
               (_seed0 (let ((b0 (make-u8vector bpb 0)))
                         (emmu-slab-read-bytes! s-arena (emmu-seq-block-at seq-cs 0) b0 0 bpb)
                         (emuu-canonical-pool-intern! p-pool 1 1 0 b0)))
               (rc-cs  (router-execute-causal-clause-filtered-cut!
                         s-arena seq-cs ep
                         weave-tenant-id: "tenant-alpha" weave-domain-u64: 77
                         thinking-mode: 'certified-shortcircuit
                         tokens-per-block: 4 prompt-tokens: 4 isolated-fact-block-lens: '(4 4)
                         dead-branch-tokens: 4 live-think-tokens: 8 answer-tokens: 4
                         min-think-budget: 3 goal-certified-at-step: 4
                         observed-coactive-experts: '(3 4)
                         observed-margin: 5.0
                         tombstone-retracted-clauses: '(5))))
          (check (router-causal-clause-cut-receipt-admitted? rc-cs) => #t)
          (check (router-causal-clause-cut-receipt-turn-close-reason rc-cs) => 'force-close-certified)
          (check (router-causal-clause-cut-receipt-think-tokens-emitted rc-cs) => 4)
          (check (router-causal-clause-cut-receipt-oopp-fact-waves-planned rc-cs) => 2)
          (check (> (router-causal-clause-cut-receipt-moe-experts-unloaded rc-cs) 0) => #t)
          (check (router-causal-clause-cut-receipt-active-zero-bleed? rc-cs) => #t)
          (check (router-causal-clause-cut-receipt-audit-view-exact-recall? rc-cs) => #t)
          (check (router-causal-clause-cut-receipt-turn-next-reprefill-waves rc-cs) => 0)
          (check (>= (router-causal-clause-cut-receipt-elided-dead-or-folded-blocks rc-cs) 2) => #t)
          (check (router-causal-clause-cut-receipt-resurrected-dead-clauses rc-cs) => 0)
          (let ((wc (router-causal-clause-cut-receipt-clause-filtered-wire-bytes rc-cs))
                (wu (router-causal-clause-cut-receipt-unfiltered-progressive-wire-bytes rc-cs))
                (ws (router-causal-clause-cut-receipt-split-merkle-full-wire-bytes rc-cs))
                (wm (router-causal-clause-cut-receipt-monolithic-wire-bytes rc-cs)))
            (check (< wc wu) => #t)
            (check (< wu ws) => #t)
            (check (< ws wm) => #t)
            (check (> (router-causal-clause-cut-receipt-wire-shannon-gain rc-cs) 2.0) => #t))
          (let ((rc-xt (router-execute-causal-clause-filtered-cut!
                         s-arena seq-cs ep weave-tenant-id: "tenant-intruder" weave-domain-u64: 77)))
            (check (router-causal-clause-cut-receipt-admitted? rc-xt) => #f)
            (check (router-causal-clause-cut-receipt-mode rc-xt) => 'fail-closed-cross-tenant)))))

    (test-case "CCB-2: Down-dispatched (oopp +block-isolated-attention) Super32 SGPT x CEGAR progressive bitplanes"
      (let* ((dim 16)
             (tbl (sgpt-page-table-create dim ball-leaf-cap: 2))
             (mk-vec (lambda (base tweak0 tweak1)
                       (let ((v (make-f32vector dim base)))
                         (f32vector-set! v 0 tweak0)
                         (f32vector-set! v 1 tweak1)
                         v)))
             (ins! (lambda (pid v z0? tier)
                     (let ((lo (make-f32vector dim 0.0))
                           (hi (make-f32vector dim 0.0)))
                       (let lp ((i 0))
                         (when (fx< i dim)
                           (f32vector-set! lo i (fl- (f32vector-ref v i) 0.02))
                           (f32vector-set! hi i (fl+ (f32vector-ref v i) 0.02))
                           (lp (fx+ i 1))))
                       (sgpt-page-table-insert-block! tbl pid lo hi zone0-anchor?: z0? tier: tier)
                       (cons pid v))))
             (p0 (ins! 0 (mk-vec 0.10  0.50  0.20) #t 's0-pinned))
             (p1 (ins! 1 (mk-vec -0.40 -0.30 -0.20) #f 's2-demoted))
             (p2 (ins! 2 (mk-vec -0.50 -0.40 -0.30) #f 's2-demoted))
             (p3 (ins! 3 (mk-vec 0.05 -2.4000000  7.0000) #f 's2-demoted))
             (p4 (ins! 4 (mk-vec 0.05 -2.3500000  7.0200) #f 's2-demoted))
             (p5 (ins! 5 (mk-vec 0.50 -4.0000000  9.0000) #f 's0-pinned))
             (p6 (ins! 6 (mk-vec -0.60 -0.50 -0.40) #f 's3-archive))
             (p7 (ins! 7 (mk-vec -0.70 -0.60 -0.50) #f 's3-archive))
             (alist (list p0 p1 p2 p3 p4 p5 p6 p7)))
        (check (sgpt-page-table-demote-cold-block! tbl 0) => 'zone0-pinned-immune)
        (check (sgpt-page-table-demote-cold-block! tbl 3) => 's2-demoted)
        (sgpt-page-table-dred-defeat! tbl 5)
        (sgpt-page-table-rebuild-balls! tbl)
        (let ((q-wide (make-f32vector dim 0.0)))
          (f32vector-set! q-wide 0 -3.0)
          (f32vector-set! q-wide 1 0.1)
          (let ((rc-w (router-dispatch-oopp-super32-bitplane-prefetch!
                        tbl q-wide alist 0.5 3 delayed-needle-page-id: 3)))
            (check (oopp-attn.super32-bitplane-attention-receipt-admitted? rc-w) => #t)
            (check (oopp-attn.super32-bitplane-attention-receipt-zone0-pinned-preserved? rc-w) => #t)
            (check (oopp-attn.super32-bitplane-attention-receipt-delayed-needle-recalled? rc-w) => #t)
            (check (>= (oopp-attn.super32-bitplane-attention-receipt-dred-zombies-blocked rc-w) 1) => #t)
            (check (memv 5 (oopp-attn.super32-bitplane-attention-receipt-mounted-page-ids rc-w)) => #f)
            (check (oopp-attn.super32-bitplane-attention-receipt-lsb-escalated-pages rc-w) => 0)
            (check (oopp-attn.super32-bitplane-attention-receipt-zero-ulp-winner-parity? rc-w) => #t)
            (check (< (* 2 (oopp-attn.super32-bitplane-attention-receipt-physical-paged-bytes rc-w))
                      (oopp-attn.super32-bitplane-attention-receipt-dense-16bit-bytes rc-w)) => #t)))
        (let ((q-tie (make-f32vector dim 0.0)))
          (f32vector-set! (cdr p3) 0 -2.400090)
          (f32vector-set! q-tie 0 -0.40)
          (f32vector-set! q-tie 1 1.00)
          (let ((rc-t (router-dispatch-oopp-super32-bitplane-prefetch!
                        tbl q-tie alist 1.0 3 delayed-needle-page-id: 3)))
            (check (oopp-attn.super32-bitplane-attention-receipt-admitted? rc-t) => #t)
            (check (oopp-attn.super32-bitplane-attention-receipt-static-4bit-flipped? rc-t) => #t)
            (check (>= (oopp-attn.super32-bitplane-attention-receipt-lsb-escalated-pages rc-t) 2) => #t)
            (check (oopp-attn.super32-bitplane-attention-receipt-zero-ulp-winner-parity? rc-t) => #t)
            (check (oopp-attn.super32-bitplane-attention-receipt-prefetched-winner-id rc-t)
                   => (oopp-attn.super32-bitplane-attention-receipt-exact-0ulp-winner-id rc-t))))))

    (test-case "CCB-3: Hardware-counter closed-loop 4D Pareto S-Tile-Lang Super-Wave promotion, zero-tear staging & circuit-breaker"
      (reset-router-quiescent-superwave-metrics!)
      (flush-superwave-dispatch-cache!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((c3 obl5) (%make-c3-and-5obl)))
              (let* ((coord (create-router-quiescent-superwave-coordinator
                              c3 obl5 initial-wait-us: 1500 initial-dram-bytes: 8388608
                              initial-energy-uj: 24000 initial-risk-mnats: 78))
                     (cwin  (create-router-hardware-counter-window window-capacity: 6))
                     (spec  (.mix (.o .emit-kernel-source:
                                      (lambda (cfg)
                                        (list (cons 'language 'ascendc-bare-cce)
                                              (cons 'entry-name "kont_rmsnorm_swiglu_cce")
                                              (cons 'source-code
                                                    (call-with-output-string
                                                      (lambda (p) (display "/* AscendC */ " p) (write cfg p))))
                                              (cons 'audit-0ulp-ok? #t)
                                              (cons 'audit-pipe-ok? #t)
                                              (cons 'audit-sram-ok? #t))))
                                  STileRmsNormSwiGluAscendSpec.))
                     (op-nm (.@ spec operator-name))
                     (bk-nm (.@ spec backend))
                     (base-r (.call spec .evaluate-candidate '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))))
                     (mid-r  (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))))
                     (fast-r (.call spec .evaluate-candidate '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))))
                     (art1   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))
                               mid-r base-r constraint-rev: 1 constraint-label: "rev1"
                               proto-name: 'CounterChampV1.))
                     (art2   (crystallize-s-tile-lang-champion
                               spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                               fast-r base-r constraint-rev: 2 constraint-label: "rev2"
                               proto-name: 'CounterChampV2.))
                     (rec1   "counter-pareto:v1")
                     (dig1   (formal-proof-kernel-attest-digest rec1))
                     (rec2   "counter-pareto:v2")
                     (dig2   (formal-proof-kernel-attest-digest rec2)))
                (router-record-hardware-counter-sample! cwin 1260 6200000 20000 72)
                (router-record-hardware-counter-sample! cwin 1240 6100000 19800 71)
                (let ((ev1 (router-closed-loop-counter-pareto-step!
                             coord cwin op-nm bk-nm
                             candidate-spec: spec candidate-artifact: art1
                             canonical-recipe: rec1 claimed-digest: dig1)))
                  (check (router-counter-pareto-evolution-receipt-admitted? ev1) => #t)
                  (check (router-counter-pareto-evolution-receipt-committed-quiescent? ev1) => #t)
                  (check (router-counter-pareto-evolution-receipt-pending-mask ev1) => #b01000)
                  (check (router-counter-pareto-evolution-receipt-recertified-mask ev1) => #b11111)
                  (check (router-counter-pareto-evolution-receipt-active-champion-proto ev1) => 'CounterChampV1.))
                (let* ((t1   (router-begin-vsync-persistent-superwave-turn!
                               coord 'ascend-910c 'hybrid-gdn-moe 'q4_0 16 1024 1024 operator-spec: spec))
                       (_s2a (router-record-hardware-counter-sample! cwin 980 5100000 16800 66))
                       (_s2b (router-record-hardware-counter-sample! cwin 960 5000000 16500 65))
                       (gen1 (superwave-dispatch-cache-generation))
                       (ev2  (router-closed-loop-counter-pareto-step!
                               coord cwin op-nm bk-nm
                               candidate-spec: spec candidate-artifact: art2
                               canonical-recipe: rec2 claimed-digest: dig2)))
                  (check (router-vsync-superwave-turn-receipt-active-champion-proto t1) => 'CounterChampV1.)
                  (check (router-counter-pareto-evolution-receipt-admitted? ev2) => #t)
                  (check (router-counter-pareto-evolution-receipt-staged-zero-tear? ev2) => #t)
                  (check (router-counter-pareto-evolution-receipt-active-champion-proto ev2) => 'CounterChampV1.)
                  (let ((dres (router-end-quiescent-superwave-turn! coord)))
                    (check (cdr (assq 'quiescent-drained? dres)) => #t)
                    (check (> (cdr (assq 'superwave-cache-generation dres)) gen1) => #t)
                    (check (.@ (dispatcher-active-champion
                                 (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                                 op-nm bk-nm) proto-name) => 'CounterChampV2.)))
                (router-record-hardware-counter-sample!
                  cwin 950 5000000 16500 65 parity-ok?: #f nan-inf-count: 2)
                (let ((ev-cb (router-closed-loop-counter-pareto-step! coord cwin op-nm bk-nm)))
                  (check (router-counter-pareto-evolution-receipt-admitted? ev-cb) => #f)
                  (check (router-counter-pareto-evolution-receipt-circuit-breaker-tripped? ev-cb) => #t)
                  (check (router-counter-pareto-evolution-receipt-quarantined? ev-cb) => #t)
                  (check (router-counter-pareto-evolution-receipt-active-champion-proto ev-cb) => 'CounterChampV1.))
                (router-record-hardware-counter-sample! cwin 900 4800000 16000 62)
                (router-record-hardware-counter-sample! cwin 890 4800000 15900 61)
                (let ((ev-re (router-closed-loop-counter-pareto-step!
                               coord cwin op-nm bk-nm
                               candidate-spec: spec candidate-artifact: art2
                               canonical-recipe: rec2 claimed-digest: dig2)))
                  (check (router-counter-pareto-evolution-receipt-admitted? ev-re) => #f)
                  (check (router-counter-pareto-evolution-receipt-quarantined? ev-re) => #t))))))))))
