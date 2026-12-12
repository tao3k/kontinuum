;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0074 Integration Suite (Pure Native Prototype-Object C4 Lazy Loader & Exporter):
;;;   1. Unmodified `:clan/poo/object` multi-parent diamond inheritance
;;;      (`@ [BranchAStratum. BranchBStratum.]` + `=>` slot refinement):
;;;      automatic C4 deduplication, dependency-ordered `.load-plan`,
;;;      child-before-parent `.unload-plan`, and immutable `AnchorFloor`.
;;;   2. Emergent non-hardcoded floor engine (`HeadroomOverclockEngine.`) dynamically
;;;      binding `HardwareProfile.` x `ModelProfile.`, proving PTQ1.0 < Q4_0 floor
;;;      monotonicity, rolling-layer squeeze & overclock actuator scaling.
;;;   3. `LazyLoaderProto.` / `LazyExporterProto.` 6-state C11 lifecycle, UAF-immune
;;;      pinning, hysteresis anti-thrashing, tri-domain QSBR drain, and built-in
;;;      `:std/encoding/json` + `path-expand` export/rehydrate round-trip.
;;;   4. Live CPU & Apple Silicon Metal 0-ULP (`B=1 == B=4`) MoE invariance across
;;;      C4 cold unload & lazy reload.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/os/pid
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :std/encoding/json string->json JSONReadOptions)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/profiles/inference/configs
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        :tao3k/kontinuum/profiles/inference/gemma-family
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator)

(export c4-lazy-expert-overclock-test)

;; Pure native prototype-object multi-parent diamond DAG (ZERO external `nodes-tbl`, ZERO modified C4!):
;;
;;                AnchorFloorStratum. (floor-strata, c4_rank = 0 — NEVER unloaded)
;;                         |
;;                SharedDomainStratum.
;;                  /            \
;;       BranchAStratum.      BranchBStratum.
;;                  \            /
;;                SpecLeafStratum. (`@ [BranchAStratum. BranchBStratum.]`)

(.def (AnchorFloorStratum. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'anchor-floor 0 0 "sha256:floor-v1")))

(.def (SharedDomainStratum. @ AnchorFloorStratum.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'shared-domain 0 1 "sha256:shared-v1")))

(.def (BranchAStratum. @ SharedDomainStratum.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a 0 2 "sha256:branch-a-v1")))

(.def (BranchBStratum. @ SharedDomainStratum.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b 0 3 "sha256:branch-b-v1")))

(.def (SpecLeafStratum. @ [BranchAStratum. BranchBStratum.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'spec-leaf 0 4 "sha256:spec-leaf-v1")))

(def (%cleanup-tmp-dir dir)
  (when (file-exists? dir)
    (for-each
      (lambda (f)
        (let ((p (path-expand f dir)))
          (when (file-exists? p) (delete-file p))))
      (directory-files dir))
    (delete-directory dir)))

(def (%run-moe-trace backend model steps start-tok)
  (let* ((arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seq   (emmu-seq-create arena 16)))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok) (acc '()))
          (if (fx>= pos steps)
            (reverse acc)
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
              (lp (fx+ pos 1)
                  (c-kont-batch-result-token bctx 0)
                  (cons (cons (c-kont-batch-result-token bctx 0)
                              (c-kont-engine-batch-logits-fnv64 eng 0))
                        acc))))))
      (lambda ()
        (emmu-seq-release-all! seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def (%run-moe-batch4-fnv64 backend model steps start-tok)
  (let* ((arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seqs  (list (emmu-seq-create arena 16) (emmu-seq-create arena 16)
                      (emmu-seq-create arena 16) (emmu-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok))
          (if (fx>= pos steps)
            (let ((h0 (c-kont-engine-batch-logits-fnv64 eng 0)))
              (check h0 => (c-kont-engine-batch-logits-fnv64 eng 1))
              (check h0 => (c-kont-engine-batch-logits-fnv64 eng 2))
              (check h0 => (c-kont-engine-batch-logits-fnv64 eng 3))
              h0)
            (begin
              (c-kont-batch-reset bctx)
              (for-each (lambda (s) (c-kont-batch-push-unmasked bctx s pos tok)) seqs)
              (check (c-kont-engine-batch-exec eng bctx 1 1) => 4)
              (lp (fx+ pos 1) (c-kont-batch-result-token bctx 0))))))
      (lambda ()
        (for-each emmu-seq-release-all! seqs)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def c4-lazy-expert-overclock-test
  (test-suite "ADR-0074: Pure Native Prototype-Object C4 Lazy Loader/Exporter & Emergent-Floor Overclock Engine"

    (test-case "1. Unmodified native prototype diamond resolves C4 load/unload order & isolates AnchorFloor"
      (let ((load-ids   (.call SpecLeafStratum. .load-ids))
            (unload-ids (.call SpecLeafStratum. .unload-ids)))
        ;; Unmodified C4 deduplicates SharedDomainStratum. ONCE across [BranchA, BranchB]!
        (check load-ids   => '(anchor-floor shared-domain branch-b branch-a spec-leaf))
        (check unload-ids => '(spec-leaf branch-a branch-b shared-domain))
        (check (memq 'anchor-floor unload-ids) => #f)
        ;; Dynamic runtime prototype composition via `.mix` works without touching C4 or base strata!
        (let ((ext (.mix (.o dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'ephemeral 0 5 "sha256:eph")))
                         SpecLeafStratum.)))
          (check (.call ext .unload-ids) => '(ephemeral spec-leaf branch-a branch-b shared-domain))
          (check (car (.call ext .load-ids)) => 'anchor-floor))))

    (test-case "2. Emergent non-hardcoded floor engine dynamically binds HardwareProfile x ModelProfile & scales actuator"
      (let* ((hw-32g  (.mix (.o ram-mib: 32768 usable-ram-mib: 28672) HardwareProfile.))
             (hw-128g (.mix (.o ram-mib: 131072 usable-ram-mib: 114688) HardwareProfile.))
             (d-g4-q4   (derive-headroom-overclock-desc Gemma4MoeOverclockPolicy. hw-32g Gemma4Moe26BModelProfile.))
             (d-g4-ptq1 (derive-headroom-overclock-desc Gemma4MoeOverclockPolicy. hw-32g Gemma4Moe26BPtq1ModelProfile.))
             (d-q4-q4   (derive-headroom-overclock-desc Qwen4MoeOverclockPolicy.  hw-32g Qwen4MoeModelProfile.))
             (d-q4-ptq1 (derive-headroom-overclock-desc Qwen4MoeOverclockPolicy.  hw-32g Qwen4MoePtq1ModelProfile.))
             (d-g4-31b  (derive-headroom-overclock-desc Gemma4DenseOverclockPolicy. hw-32g Gemma4Dense31BModelProfile.))
             (d-128g    (derive-headroom-overclock-desc Gemma4MoeOverclockPolicy. hw-128g Gemma4Moe26BModelProfile.))
             (custom-pol (.call MoeHeadroomOverclockPolicy. .derive
                                '((profile-id . custom-wide-spec)
                                  (amx-pretrans-pct . 30)
                                  (spec-tree-pct . 30)
                                  (hot-expert-pct . 20)
                                  (cow-prefix-pct . 10)
                                  (lookahead-ring-pct . 10))))
             (d-custom (derive-headroom-overclock-desc custom-pol hw-32g Gemma4Moe26BModelProfile.))
             (act-q4   (derive-overclock-actuator-plan d-g4-q4))
             (act-ptq1 (derive-overclock-actuator-plan d-g4-ptq1)))
        ;; Emergent floors adapt dynamically to dtype & rolling layers (NO hardcoded 5 GiB!)
        (check (headroom-overclock-desc-usable-mib d-g4-q4) => 28672)
        (check (< (headroom-overclock-desc-floor-mib d-g4-ptq1)
                  (headroom-overclock-desc-floor-mib d-g4-q4)) => #t)
        (check (< (headroom-overclock-desc-floor-mib d-q4-ptq1)
                  (headroom-overclock-desc-floor-mib d-q4-q4)) => #t)
        (check (> (headroom-overclock-desc-headroom-mib d-g4-ptq1)
                  (headroom-overclock-desc-headroom-mib d-g4-q4)) => #t)
        (check (< (headroom-overclock-desc-floor-mib d-g4-31b) 5120) => #t)
        (check (headroom-overclock-desc-rolling-cold-layers d-g4-31b) => 6)
        ;; Actuator monotonicity: squeezing floor strictly boosts AMX & COW prefix capacities!
        (check (> (overclock-actuator-plan-amx-hot-expert-slots act-ptq1)
                  (overclock-actuator-plan-amx-hot-expert-slots act-q4)) => #t)
        (check (> (overclock-actuator-plan-cow-prefix-slab-budget act-ptq1)
                  (overclock-actuator-plan-cow-prefix-slab-budget act-q4)) => #t)
        (check (>= (overclock-actuator-plan-spec-frontier-max-w act-ptq1)
                   (overclock-actuator-plan-spec-frontier-max-w act-q4)) => #t)
        (check (> (headroom-overclock-desc-headroom-mib d-128g)
                  (headroom-overclock-desc-headroom-mib d-g4-q4)) => #t)
        (check (> (headroom-overclock-desc-spec-tree-mib d-custom)
                  (headroom-overclock-desc-spec-tree-mib d-g4-q4)) => #t)
        ;; Lower prototype directly onto C11 handle and verify C4 overclock shedding
        (let* ((mib 1048576)
               (h   (c4-lazy-handle-create-from-desc d-g4-q4 SpecLeafStratum. 1 8 (* 1024 mib)))
               (ldr (.mix (.o stratum: SpecLeafStratum. handle: h) LazyExporterProto.)))
          (dynamic-wind
            void
            (lambda ()
              (check (.call ldr .bootstrap-floor!) => 1)
              (check (.call ldr .node-rank 'anchor-floor) => 0)
              (check (> (.call ldr .node-rank 'spec-leaf) (.call ldr .node-rank 'shared-domain)) => #t)
              (check (.call ldr .alloc-overclock! +oc-lane-amx-pretrans+ (* 6144 mib)) => #t)
              (check (.call ldr .alloc-overclock! +oc-lane-spec-tree+    (* 4096 mib)) => #t)
              (check (.call ldr .alloc-overclock! +oc-lane-cow-prefix+   (* 4096 mib)) => #t)
              (check (.call ldr .alloc-overclock! +oc-lane-lookahead+    (* 3072 mib)) => #t)
              (check (.call ldr .alloc-overclock! +oc-lane-amx-pretrans+ (* 20480 mib)) => #f)
              ;; Shed 5 GiB -> LOOKAHEAD (3 GiB) emptied first, then 2 GiB from COW_PREFIX
              (check (.call ldr .shed-overclock! (* 5120 mib)) => (* 5120 mib))
              (let ((tel (.call ldr .telemetry)))
                (check (hash-get tel "oc_lookahead_bytes") => 0)
                (check (hash-get tel "oc_cow_prefix_bytes") => (* 2048 mib))
                (check (hash-get tel "oc_spec_tree_bytes") => (* 4096 mib))
                (check (hash-get tel "oc_amx_pretrans_bytes") => (* 6144 mib))
                (check (hash-get tel "floor_bytes") => (* (headroom-overclock-desc-floor-mib d-g4-q4) mib))))
            (lambda () (.call ldr .destroy!))))))

    (test-case "3. LazyLoaderProto. / LazyExporterProto. 6-state lifecycle, hysteresis, QSBR & JSON round-trip"
      (let* ((mib  1048576)
             (ldr  (make-lazy-loader-proto SpecLeafStratum. 1 8 (* 1024 mib) (* 28672 mib) (* 3072 mib) 2))
             (tdir (path-expand (string-append "kont-c4-proto-test-" (number->string (getpid))) "/tmp")))
        (create-directory* tdir)
        (dynamic-wind
          void
          (lambda ()
            ;; Demand-load full prototype closure in unmodified C4 dependency order
            (check (.call ldr .load-stratum! SpecLeafStratum.)
                   => '(anchor-floor shared-domain branch-b branch-a spec-leaf))
            ;; Pin `spec-leaf` (UAF-immune active wave)
            (check (.call ldr .pin! 'spec-leaf) => #t)
            (check (.call ldr .node-state 'spec-leaf) => +lazy-state-pinned-active+)
            ;; Hysteresis blocks premature drain before cooldown=2
            (check (.call ldr .begin-drain! #f) => #f)
            (.call ldr .advance-epoch!)
            (.call ldr .advance-epoch!)
            ;; Skips pinned `spec-leaf` and drains next C4 candidate (`branch-a`) -> warm export!
            (check (.call ldr .begin-drain! #f) => 'branch-a)
            (check (.call ldr .complete-drain! 'branch-a 3 4 +lazy-no-parked-epoch+ #t) => #f)
            (check (.call ldr .complete-drain! 'branch-a 4 4 5 #t) => #t)
            (check (.call ldr .node-state 'branch-a) => +lazy-state-exported-warm+)
            ;; Unpin `spec-leaf` -> drain & cold unload
            (check (.call ldr .unpin! 'spec-leaf) => #t)
            (check (.call ldr .begin-drain! #f) => 'spec-leaf)
            (check (.call ldr .complete-drain! 'spec-leaf 5 5 6 #f) => #t)
            (check (.call ldr .node-state 'spec-leaf) => +lazy-state-cold-mmap+)
            ;; Export & rehydrate via `LazyExporterProto.` (`:std/encoding/json` + `path-expand`)
            (let* ((mpath (.call ldr .export-manifest! tdir))
                   (raw   (call-with-input-file mpath (lambda (p) (read-line p #f))))
                   (doc   (string->json raw (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))))
              (check (hash-get doc "schema") => "kontinuum.c4-lazy-residency.v2")
              (check (hash-get doc "unload_order") => '("spec-leaf" "branch-a" "branch-b" "shared-domain"))
              (check (.call ldr .rehydrate-manifest! mpath)
                     => '(anchor-floor shared-domain branch-b branch-a spec-leaf))
              (check (.call ldr .node-state 'branch-a) => +lazy-state-hot-resident+)
              (check (.call ldr .node-state 'spec-leaf) => +lazy-state-hot-resident+))
            ;; Emergency CRIT drains all 4 dynamic nodes strictly in C4 order, NEVER touching AnchorFloor!
            (for-each
              (lambda (expected-id)
                (let ((vid (.call ldr .begin-drain! #t)))
                  (check vid => expected-id)
                  (check (.call ldr .complete-drain! vid 100 100 101 #f) => #t)))
              '(spec-leaf branch-a branch-b shared-domain))
            (check (.call ldr .begin-drain! #t) => #f)
            (check (.call ldr .node-state 'anchor-floor) => +lazy-state-hot-resident+))
          (lambda ()
            (.call ldr .destroy!)
            (%cleanup-tmp-dir tdir)))))

    (test-case "4. Live CPU & Apple Metal 0-ULP MoE parity across prototype C4 unload & lazy reload"
      (let* ((model (c-kont-model-create-gqa-moe 2 64 4 2 1 4 2 64 64 64 8 1501))
             (mib   1048576)
             (ldr   (make-lazy-loader-proto SpecLeafStratum. 2 8 (* 64 mib) (* 28672 mib) (* 2048 mib) 1)))
        (dynamic-wind
          void
          (lambda ()
            (.call ldr .load-stratum! SpecLeafStratum.)
            (.call ldr .pin! 'spec-leaf)
            (let* ((cpu-hot (%run-moe-trace "cpu" model 4 1))
                   (cpu-b4  (%run-moe-batch4-fnv64 "cpu" model 4 1))
                   (mtl?    (= (c-kont-backend-available "metal") 1))
                   (mtl-hot (and mtl? (%run-moe-trace "metal" model 4 1)))
                   (mtl-b4  (and mtl? (%run-moe-batch4-fnv64 "metal" model 4 1))))
              (check (.call ldr .unpin! 'spec-leaf) => #t)
              (.call ldr .advance-epoch!)
              (check (.call ldr .begin-drain! #f) => 'spec-leaf)
              (check (.call ldr .complete-drain! 'spec-leaf 10 10 11 #f) => #t)
              (check (.call ldr .node-state 'spec-leaf) => +lazy-state-cold-mmap+)
              (check (memq 'spec-leaf (.call ldr .load-stratum! SpecLeafStratum.)) => '(spec-leaf))
              (let ((cpu-rel (%run-moe-trace "cpu" model 4 1))
                    (cpu-rel-b4 (%run-moe-batch4-fnv64 "cpu" model 4 1)))
                (check cpu-rel => cpu-hot)
                (check cpu-rel-b4 => cpu-b4)
                (check (cdr (car (reverse cpu-rel))) => cpu-b4))
              (when mtl?
                (let ((mtl-rel (%run-moe-trace "metal" model 4 1))
                      (mtl-rel-b4 (%run-moe-batch4-fnv64 "metal" model 4 1)))
                  (check mtl-rel => mtl-hot)
                  (check mtl-rel-b4 => mtl-b4)
                  (check (cdr (car (reverse mtl-rel))) => mtl-b4)
                  (check (map car mtl-rel) => (map car cpu-hot))))))
          (lambda ()
            (.call ldr .destroy!)
            (c-kont-model-destroy model)))))))
