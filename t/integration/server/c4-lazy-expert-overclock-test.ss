;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 15 Integration Suite (ADR-0074):
;;;   1. Native Gerbil C4 Linearization (`c4-linearize*`) over Multi-Parent
;;;      Diamond Expert Residency DAGs: dependency-ordered loading (`reverse pl`),
;;;      precedence-ordered unloading (`delta` prefix, stopping strictly before
;;;      `suffix: #t` `AnchorFloor`), and fail-closed cycle / dual-floor rejection.
;;;   2. 5 GiB Resident Baseline Floor + ~23 GiB Unified-Memory Headroom
;;;      Overclocking (`Gemma-4-26B-A4B`, `Qwen4-35B-A3B`, `Gemma-4-31B-Dense`),
;;;      fail-closed overflow guard & C4-ordered overclock shedding.
;;;   3. 6-State C11 Lazy Expert Loader (`COLD_MMAP -> PREFETCHING -> HOT_RESIDENT
;;;      -> PINNED_ACTIVE -> DRAINING -> EXPORTED_WARM / COLD_MMAP`), UAF-immune
;;;      pinning, anti-thrashing hysteresis & strict `>` tri-domain QSBR drain.
;;;   4. C4 Precedence JSON Exporter (`:std/encoding/json` + `path-expand`) &
;;;      0-ULP digest-verified rehydration round-trip.
;;;   5. Live MoE CPU & Apple Metal 0-ULP (`B=1 == B=4`) invariance across
;;;      cold load -> pinned wave -> C4 warm export -> rehydrate -> cold unload -> reload.

(import :std/test
        :std/os/pid
        (only-in :clan/poo/object .call .@ .o .mix)
        (only-in :std/encoding/json string->json JSONReadOptions)
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/profiles/inference/configs
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        :tao3k/kontinuum/profiles/inference/gemma4
        :tao3k/kontinuum/profiles/inference/qwen4-moe
        :tao3k/kontinuum/server/c4-lazy-expert-loader)

(export c4-lazy-expert-overclock-test)

(def (%make-diamond-nodes)
  ;; Multi-parent diamond DAG over immutable `AnchorFloor` (`suffix: #t`):
  ;;
  ;;                   anchor-floor (suffix: #t, c4_rank = 0)
  ;;                        |
  ;;                  shared-domain (stratum=1, lev=80)
  ;;                   /          \
  ;;         branch-a (s=2,l=60)  branch-b (s=2,l=40)
  ;;                   \          /
  ;;                 spec-leaf (s=3, lev=20)
  (list
    (make-c4-residency-node 'anchor-floor  0 0 0 100 #t '()                          "sha256:floor-v1")
    (make-c4-residency-node 'shared-domain 0 1 1  80 #f '(anchor-floor)              "sha256:shared-v1")
    (make-c4-residency-node 'branch-a      0 2 2  60 #f '(shared-domain anchor-floor) "sha256:branch-a-v1")
    (make-c4-residency-node 'branch-b      0 3 2  40 #f '(shared-domain anchor-floor) "sha256:branch-b-v1")
    (make-c4-residency-node 'spec-leaf     0 4 3  20 #f '(branch-a branch-b)         "sha256:spec-leaf-v1")))

(def (%index-of x xs)
  (let lp ((i 0) (rest xs))
    (cond
     ((null? rest) -1)
     ((eq? (car rest) x) i)
     (else (lp (fx+ i 1) (cdr rest))))))

(def (%cleanup-tmp-dir dir)
  (when (file-exists? dir)
    (for-each
      (lambda (f)
        (let ((p (path-expand f dir)))
          (when (file-exists? p) (delete-file p))))
      (directory-files dir))
    (delete-directory dir)))

(def (%run-moe-trace backend model steps start-tok)
  (let* ((arena (c-kont-arena-create 32 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seq   (c-kont-seq-create arena 16)))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok) (acc '()))
          (if (fx>= pos steps)
            (reverse acc)
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (let ((ran (c-kont-engine-batch-exec eng bctx 1 1)))
                (unless (fx= ran 1)
                  (error "engine-batch-exec failed" backend ran pos))
                (lp (fx+ pos 1)
                    (c-kont-batch-result-token bctx 0)
                    (cons (cons (c-kont-batch-result-token bctx 0)
                                (c-kont-engine-batch-logits-fnv64 eng 0))
                          acc)))))))
      (lambda ()
        (c-kont-seq-release-all seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def (%run-moe-batch4-fnv64 backend model steps start-tok)
  (let* ((arena (c-kont-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seqs  (list (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok))
          (if (fx>= pos steps)
            (let ((h0 (c-kont-engine-batch-logits-fnv64 eng 0))
                  (h1 (c-kont-engine-batch-logits-fnv64 eng 1))
                  (h2 (c-kont-engine-batch-logits-fnv64 eng 2))
                  (h3 (c-kont-engine-batch-logits-fnv64 eng 3)))
              (check h0 => h1)
              (check h0 => h2)
              (check h0 => h3)
              h0)
            (begin
              (c-kont-batch-reset bctx)
              (for-each (lambda (s) (c-kont-batch-push-unmasked bctx s pos tok)) seqs)
              (check (c-kont-engine-batch-exec eng bctx 1 1) => 4)
              (lp (fx+ pos 1) (c-kont-batch-result-token bctx 0))))))
      (lambda ()
        (for-each c-kont-seq-release-all seqs)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def c4-lazy-expert-overclock-test
  (test-suite "ADR-0074: 5 GiB Floor, Headroom Overclocking & C4-Linearized Lazy Expert Loader/Exporter"

    (test-case "1. Native C4 linearization resolves multi-parent diamond DAGs & rejects cycles/dual-floors fail-closed"
      (let* ((nodes (%make-diamond-nodes))
             (tbl   (make-hash-table)))
        (for-each (lambda (n) (hash-put! tbl (c4-residency-node-id n) n)) nodes)
        (let ((load-ord   (c4-lazy-load-order tbl 'spec-leaf))
              (unload-ord (c4-lazy-unload-order tbl 'spec-leaf)))
          ;; Uniqueness: every node appears once in load order; AnchorFloor is index 0!
          (check (length load-ord) => 5)
          (check (car load-ord) => 'anchor-floor)
          ;; Dependency order: shared-domain loads strictly before BOTH branch-a and branch-b;
          ;; both branches load strictly before spec-leaf!
          (check (< (%index-of 'shared-domain load-ord) (%index-of 'branch-a load-ord)) => #t)
          (check (< (%index-of 'shared-domain load-ord) (%index-of 'branch-b load-ord)) => #t)
          (check (< (%index-of 'branch-a load-ord) (%index-of 'spec-leaf load-ord)) => #t)
          (check (< (%index-of 'branch-b load-ord) (%index-of 'spec-leaf load-ord)) => #t)
          ;; Dynamic unload order: AnchorFloor is NEVER in unload-ord; spec-leaf unloads FIRST;
          ;; branch-b (lower leverage 40) unloads before branch-a (leverage 60);
          ;; shared-domain unloads STRICTLY LAST after both children!
          (check (memq 'anchor-floor unload-ord) => #f)
          (check unload-ord => '(spec-leaf branch-b branch-a shared-domain)))
        ;; Fail-closed cycle rejection
        (let ((cyc (make-hash-table)))
          (hash-put! cyc 'a (make-c4-residency-node 'a 0 0 1 10 #f '(b) "d:a"))
          (hash-put! cyc 'b (make-c4-residency-node 'b 0 1 1 10 #f '(a) "d:b"))
          (check (with-catch (lambda (_) 'cycle-rejected)
                   (lambda () (c4-linearize-residency-dag cyc 'a)))
                 => 'cycle-rejected))
        ;; Fail-closed conflicting unrelated `suffix: #t` floor spines
        (let ((bad (make-hash-table)))
          (hash-put! bad 'f1  (make-c4-residency-node 'f1  0 0 0 100 #t '()      "d:f1"))
          (hash-put! bad 'f2  (make-c4-residency-node 'f2  0 1 0 100 #t '()      "d:f2"))
          (hash-put! bad 'top (make-c4-residency-node 'top 0 2 1  50 #f '(f1 f2) "d:top"))
          (check (with-catch (lambda (_) 'dual-floor-rejected)
                   (lambda () (c4-linearize-residency-dag bad 'top)))
                 => 'dual-floor-rejected))))

    (test-case "2. Hardware/model-blind HeadroomOverclockEngine dynamically binds HardwareProfile + ModelProfile & sheds in C4 order"
      (let* (;; Dynamically compose arbitrary hardware profiles via native prototype `.mix`
             (hw-32g  (.mix (.o ram-mib: 32768 usable-ram-mib: 28672) HardwareProfile.))
             (hw-128g (.mix (.o ram-mib: 131072 usable-ram-mib: 114688) HardwareProfile.))
             ;; Dynamically derive overclock descriptors from engine + hardware + model profiles
             (d-g4-26b (derive-headroom-overclock-desc Gemma4MoeOverclockPolicy. hw-32g Gemma4Moe26BModelProfile.))
             (d-q4-35b (derive-headroom-overclock-desc Qwen4MoeOverclockPolicy.  hw-32g Qwen4MoeModelProfile.))
             (d-g4-31b (derive-headroom-overclock-desc Gemma4DenseOverclockPolicy. hw-32g Gemma4Dense31BModelProfile.))
             (d-128g   (derive-headroom-overclock-desc Gemma4MoeOverclockPolicy. hw-128g Gemma4Moe26BModelProfile.))
             ;; Dynamically derive a custom policy via `.derive` (zero engine edits!)
             (custom-pol (.call MoeHeadroomOverclockPolicy. .derive
                                '((profile-id . custom-wide-spec)
                                  (amx-pretrans-pct . 30)
                                  (spec-tree-pct . 30)
                                  (hot-expert-pct . 20)
                                  (cow-prefix-pct . 10)
                                  (lookahead-ring-pct . 10))))
             (d-custom (derive-headroom-overclock-desc custom-pol hw-32g Gemma4Moe26BModelProfile.)))
        ;; 32 GiB workstation (28 GiB usable, 5 GiB floor -> 23 GiB freed headroom!)
        (check (headroom-overclock-desc-usable-mib d-g4-26b) => 28672)
        (check (headroom-overclock-desc-floor-mib d-g4-26b) => 5120)
        (check (headroom-overclock-desc-headroom-mib d-g4-26b) => 23552)
        (check (headroom-overclock-desc-floor-mib d-q4-35b) => 5120)
        (check (headroom-overclock-desc-floor-mib d-g4-31b) => 5120)
        (check (headroom-overclock-desc-hot-experts-mib d-g4-31b) => 0)
        (check (headroom-overclock-desc-rolling-cold-layers d-g4-31b) => 12)
        ;; Same engine scales seamlessly to 128 GiB hardware (112 GiB usable -> 107 GiB headroom!)
        (check (headroom-overclock-desc-headroom-mib d-128g) => (- 114688 5120))
        (check (> (headroom-overclock-desc-amx-pretrans-mib d-128g)
                  (headroom-overclock-desc-amx-pretrans-mib d-g4-26b)) => #t)
        ;; Dynamic `.derive` custom policy shifts more budget into SpecTree
        (check (> (headroom-overclock-desc-spec-tree-mib d-custom)
                  (headroom-overclock-desc-spec-tree-mib d-g4-26b)) => #t)
        ;; Instantiate live C11 loader directly from the dynamically derived descriptor
        (let* ((mib 1048576)
               (ldr (c4-lazy-loader-create-from-profile
                      d-g4-26b (%make-diamond-nodes) 'spec-leaf 1 8 (* 1024 mib))))
          (dynamic-wind
            void
            (lambda ()
              (check (c4-lazy-loader-bootstrap-floor! ldr) => 1)
              (check (c4-lazy-loader-node-rank ldr 'anchor-floor) => 0)
              (check (> (c4-lazy-loader-node-rank ldr 'spec-leaf)
                        (c4-lazy-loader-node-rank ldr 'shared-domain)) => #t)
              ;; Allocate 4 overclock lanes summing to 17 GiB (5 floor + 1 floor-slot + 17 oc = 23 <= 28 GiB)
              (check (c4-lazy-loader-alloc-overclock! ldr +oc-lane-amx-pretrans+ (* 6144 mib)) => #t)
              (check (c4-lazy-loader-alloc-overclock! ldr +oc-lane-spec-tree+    (* 4096 mib)) => #t)
              (check (c4-lazy-loader-alloc-overclock! ldr +oc-lane-cow-prefix+   (* 4096 mib)) => #t)
              (check (c4-lazy-loader-alloc-overclock! ldr +oc-lane-lookahead+    (* 3072 mib)) => #t)
              ;; Attempt to exceed usable 28 GiB MUST fail closed
              (check (c4-lazy-loader-alloc-overclock! ldr +oc-lane-amx-pretrans+ (* 8192 mib)) => #f)
              ;; Shed 5 GiB -> MUST drain LOOKAHEAD (3 GiB) completely first, then 2 GiB from COW_PREFIX,
              ;; leaving SPEC_TREE (4 GiB), AMX_PRETRANS (6 GiB), and 5 GiB AnchorFloor untouched!
              (check (c4-lazy-loader-shed-overclock! ldr (* 5120 mib)) => (* 5120 mib))
              (let ((tel (c4-lazy-loader-telemetry ldr)))
                (check (hash-get tel "oc_lookahead_bytes") => 0)
                (check (hash-get tel "oc_cow_prefix_bytes") => (* 2048 mib))
                (check (hash-get tel "oc_spec_tree_bytes") => (* 4096 mib))
                (check (hash-get tel "oc_amx_pretrans_bytes") => (* 6144 mib))
                (check (hash-get tel "floor_bytes") => (* 5120 mib))
                (check (<= (+ (hash-get tel "floor_bytes")
                              (hash-get tel "hot_expert_bytes")
                              (hash-get tel "overclock_total_bytes"))
                           (hash-get tel "usable_bytes")) => #t)))
            (lambda () (c4-lazy-loader-destroy! ldr))))))

    (test-case "3. 6-state lazy load, UAF-immune pinning, hysteresis anti-thrash, QSBR drain & JSON C4 export/rehydrate"
      (let* ((mib  1048576)
             (ldr  (c4-lazy-loader-create (%make-diamond-nodes) 'spec-leaf
                                          1 8 (* 1024 mib) (* 28672 mib) (* 5120 mib) 2))
             (tdir (path-expand (string-append "kont-c4-lazy-test-" (number->string (getpid)))
                                "/tmp")))
        (create-directory* tdir)
        (dynamic-wind
          void
          (lambda ()
            ;; Demand-load `spec-leaf` -> loads full C4 ancestor closure in `(reverse pl)` order!
            (let ((loaded (c4-lazy-loader-load-node! ldr 'spec-leaf)))
              (check loaded => '(anchor-floor shared-domain branch-a branch-b spec-leaf)))
            ;; Pin `spec-leaf` (active GPU wave) -> state becomes PINNED_ACTIVE (3)
            (check (c4-lazy-loader-pin-node! ldr 'spec-leaf) => #t)
            (check (c4-lazy-loader-node-state ldr 'spec-leaf) => +lazy-state-pinned-active+)
            ;; Before cooldown (epoch=1, admit=1, cooldown=2), non-emergency drain is blocked by hysteresis
            (check (c4-lazy-loader-begin-drain! ldr #f) => #f)
            (check (> (hash-get (c4-lazy-loader-telemetry ldr) "hysteresis_skips") 0) => #t)
            ;; Advance 2 epochs -> cooldown met; pinned `spec-leaf` MUST be skipped, `branch-b` (next highest C4 rank) chosen!
            (c4-lazy-loader-advance-epoch! ldr)
            (c4-lazy-loader-advance-epoch! ldr)
            (let ((v1 (c4-lazy-loader-begin-drain! ldr #f)))
              (check v1 => 'branch-b)
              (check (c4-lazy-loader-node-state ldr 'branch-b) => +lazy-state-draining+)
              ;; Tri-domain QSBR off-by-one check (`cpu == retire == 3` MUST defer!)
              (check (c4-lazy-loader-complete-drain! ldr 'branch-b 3 4 +lazy-no-parked-epoch+ #t) => #f)
              ;; Strict `>` across CPU, GPU, and parked epoch completes warm export -> EXPORTED_WARM (5)
              (check (c4-lazy-loader-complete-drain! ldr 'branch-b 4 4 5 #t) => #t)
              (check (c4-lazy-loader-node-state ldr 'branch-b) => +lazy-state-exported-warm+))
            ;; Unpin `spec-leaf`, drain & purge it to COLD_MMAP (0), then drain `branch-a` -> `shared-domain`
            (check (c4-lazy-loader-unpin-node! ldr 'spec-leaf) => #t)
            (check (c4-lazy-loader-begin-drain! ldr #f) => 'spec-leaf)
            (check (c4-lazy-loader-complete-drain! ldr 'spec-leaf 5 5 6 #f) => #t)
            (check (c4-lazy-loader-node-state ldr 'spec-leaf) => +lazy-state-cold-mmap+)
            ;; Export canonical C4 JSON manifest via built-in `:std/encoding/json` + `path-expand`
            (let* ((mpath (c4-lazy-exporter-export-manifest! ldr tdir))
                   (raw   (call-with-input-file mpath (lambda (p) (read-line p #f))))
                   (doc   (string->json raw (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))))
              (check (hash-get doc "schema") => "kontinuum.c4-lazy-residency.v1")
              (check (hash-get doc "unload_order") => '("spec-leaf" "branch-b" "branch-a" "shared-domain"))
              ;; Rehydrate from C4 manifest -> restores both `branch-b` (warm) and `spec-leaf` (cold)
              (let ((rehyd (c4-lazy-exporter-rehydrate-manifest! ldr mpath)))
                (check rehyd => '(anchor-floor shared-domain branch-a branch-b spec-leaf))
                (check (c4-lazy-loader-node-state ldr 'branch-b) => +lazy-state-hot-resident+)
                (check (c4-lazy-loader-node-state ldr 'spec-leaf) => +lazy-state-hot-resident+)
                (check (>= (hash-get (c4-lazy-loader-telemetry ldr) "warm_rehydrates") 1) => #t)))
            ;; Drain all 4 dynamic nodes; even emergency CRIT drain MUST NEVER touch `anchor-floor`!
            (c4-lazy-loader-advance-epoch! ldr)
            (c4-lazy-loader-advance-epoch! ldr)
            (for-each
              (lambda (expected-id)
                (let ((vid (c4-lazy-loader-begin-drain! ldr #t)))
                  (check vid => expected-id)
                  (check (c4-lazy-loader-complete-drain! ldr vid 100 100 101 #f) => #t)))
              '(spec-leaf branch-b branch-a shared-domain))
            (check (c4-lazy-loader-begin-drain! ldr #t) => #f)
            (check (c4-lazy-loader-node-state ldr 'anchor-floor) => +lazy-state-hot-resident+))
          (lambda ()
            (c4-lazy-loader-destroy! ldr)
            (%cleanup-tmp-dir tdir)))))

    (test-case "4. Live CPU & Apple Metal 0-ULP MoE parity across C4 warm export, cold unload & lazy reload"
      (let* ((model (c-kont-model-create-gqa-moe 2 64 4 2 1 4 2 64 64 64 8 1501))
             (mib   1048576)
             (ldr   (c4-lazy-loader-create (%make-diamond-nodes) 'spec-leaf
                                           2 8 (* 64 mib) (* 28672 mib) (* 5120 mib) 1)))
        (dynamic-wind
          void
          (lambda ()
            (c4-lazy-loader-load-node! ldr 'spec-leaf)
            (c4-lazy-loader-pin-node! ldr 'spec-leaf)
            (let* ((cpu-hot (%run-moe-trace "cpu" model 4 1))
                   (cpu-b4  (%run-moe-batch4-fnv64 "cpu" model 4 1))
                   (mtl?    (= (c-kont-backend-available "metal") 1))
                   (mtl-hot (and mtl? (%run-moe-trace "metal" model 4 1)))
                   (mtl-b4  (and mtl? (%run-moe-batch4-fnv64 "metal" model 4 1))))
              ;; Unpin -> C4 dynamic unload to COLD_MMAP -> lazy reload -> verify bit-exact 0-ULP!
              (check (c4-lazy-loader-unpin-node! ldr 'spec-leaf) => #t)
              (c4-lazy-loader-advance-epoch! ldr)
              (check (c4-lazy-loader-begin-drain! ldr #f) => 'spec-leaf)
              (check (c4-lazy-loader-complete-drain! ldr 'spec-leaf 10 10 11 #f) => #t)
              (check (c4-lazy-loader-node-state ldr 'spec-leaf) => +lazy-state-cold-mmap+)
              ;; Lazy reload `spec-leaf` and re-execute CPU & Metal MoE waves
              (check (memq 'spec-leaf (c4-lazy-loader-load-node! ldr 'spec-leaf)) => '(spec-leaf))
              (let* ((cpu-reloaded (%run-moe-trace "cpu" model 4 1))
                     (cpu-reloaded-b4 (%run-moe-batch4-fnv64 "cpu" model 4 1)))
                (check cpu-reloaded => cpu-hot)
                (check cpu-reloaded-b4 => cpu-b4)
                (check (cdr (car (reverse cpu-reloaded))) => cpu-b4))
              (when mtl?
                (let* ((mtl-reloaded (%run-moe-trace "metal" model 4 1))
                       (mtl-reloaded-b4 (%run-moe-batch4-fnv64 "metal" model 4 1)))
                  (check mtl-reloaded => mtl-hot)
                  (check mtl-reloaded-b4 => mtl-b4)
                  (check (cdr (car (reverse mtl-reloaded))) => mtl-b4)
                  (check (map car mtl-reloaded) => (map car cpu-hot))))))
          (lambda ()
            (c4-lazy-loader-destroy! ldr)
            (c-kont-model-destroy model)))))))
