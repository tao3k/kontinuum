;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; REQ-IDWR-109: Pure-Scheme Runtime Governance Contracts (Scalar Admission Predicates).
;;;   Zero C FFI bindings, zero C shim wrappers, zero runtime contract headers.
;;;   Algebraically identical to offline CBMC 6.11 C11 predicates in `csrc/include/`.

(export
  c-kont-idwr-hier-level-admitted
  c-kont-idwr-memtree-leaf-admitted
  c-kont-idwr-backtrack-budget-admitted
  c-kont-idwr-symbolic-prune-admitted
  c-kont-idwr-smp-amb-admitted
  c-kont-idwr-actor-coalesce-admitted
  c-kont-idwr-consolidate-admitted
  c-kont-idwr-triplane-tx-admitted
  c-kont-idwr-residency-coevo-admitted
  c-kont-idwr-sparse-pager-admitted
  c-kont-idwr-pingpong-admitted
  c-kont-idwr-metal-moe-admitted
  c-kont-idwr-slab-fused-admitted
  c-kont-idwr-sliding-win-admitted
  c-kont-idwr-remote-hotswap-admitted
  c-kont-idwr-vm-reclaim-route-admitted
  c-kont-idwr-kernel-gov-admitted
  c-kont-idwr-unified-e2e-admitted
  c-kont-idwr-epoch-burst-admitted
  c-kont-idwr-preemptible-handoff-admitted
  c-kont-idwr-delimited-control-admitted
  c-kont-idwr-resilient-pruned-admitted
  c-kont-idwr-portable-ckpt-admitted
  c-kont-idwr-desktop-cli-admitted
  c-kont-idwr-streaming-emit-admitted
  c-kont-idwr-openai-sse-admitted
  c-kont-idwr-sse-disconn-abort-admitted
  c-kont-idwr-multiclient-serving-admitted
  c-kont-idwr-http-tool-loop-admitted
  c-kont-idwr-http-resilient-search-admitted
  c-kont-idwr-http-chat-resilience-admitted
  c-kont-idwr-session-rewind-admitted
  c-kont-idwr-session-persist-admitted
  c-kont-idwr-session-dag-branch-admitted
  c-kont-idwr-session-dag-merge-admitted
  c-kont-idwr-cli-dag-workflow-admitted
  c-kont-idwr-pruned-dag-automerge-admitted
  c-kont-idwr-epistemic-judge-admitted
  c-kont-idwr-verified-park-merge-admitted
  c-kont-idwr-formal-oracle-merge-admitted
  c-kont-idwr-dual-formal-oracle-admitted
  c-kont-idwr-proof-carrying-dag-admitted
  c-kont-idwr-proof-merkle-dag-admitted
  c-kont-idwr-persistent-proof-sched-admitted
  c-kont-idwr-verified-workflow-admitted
  c-kont-idwr-resilient-wf-diff-admitted
  c-kont-idwr-incremental-reverify-admitted
  c-kont-idwr-zerocopy-file-moe-admitted
  c-kont-idwr-zerocopy-async-ring-admitted
  c-kont-idwr-elastic-wavefront-admitted
  c-kont-idwr-spine-lda-admitted
  c-kont-idwr-ascent-spine-mig-admitted
  c-kont-idwr-depth-width-admitted
  c-kont-idwr-elastic-breath-head-admitted
  c-kont-idwr-neon-lm-head-admitted
  c-kont-idwr-e2e-4d-pipeline-admitted
  c-kont-idwr-zc-dense-router-admitted
  c-kont-idwr-cegar-cbf-admitted
  c-kont-idwr-bitplane-5d-admitted
  c-kont-idwr-predictive-5d-admitted
  c-kont-idwr-spectral-8d-admitted)

(def (c-kont-idwr-hier-level-admitted num-children depth tau-escape-milli tau-beam-milli beam-w prior-sum-milli)
  (if (or (= num-children 0) (> num-children (- 20 1)) (= depth 0) (> depth 16) (< tau-escape-milli 750) (> tau-escape-milli 1000) (< tau-beam-milli 500) (> tau-beam-milli 990) (and (not (= beam-w 1)) (not (= beam-w 2))) (not (= prior-sum-milli 1000))) 0 1))

(def (c-kont-idwr-memtree-leaf-admitted req-domain leaf-domain leaf-dred-alive spine-matched)
  (if (or (= req-domain 0) (= leaf-domain 0) (not (= req-domain leaf-domain)) (not (= leaf-dred-alive 1)) (not (= spine-matched 1))) 0 1))

(def (c-kont-idwr-backtrack-budget-admitted peak-live-ssm-slots max-ssm-budget backtracks-used max-backtracks tier3-h-spine-match)
  (if (or (= max-ssm-budget 0) (> max-ssm-budget 2) (> peak-live-ssm-slots max-ssm-budget) (> backtracks-used max-backtracks) (not (= tier3-h-spine-match 1))) 0 1))

(def (c-kont-idwr-symbolic-prune-admitted k-raw k-surviving n-eliminated n-dred-tainted forced-winner-valid gpu-skipped)
  (if (or (= k-raw 0) (> k-raw 20)) 0 (if (or (> k-surviving k-raw) (> n-eliminated k-raw)) 0 (if (not (= (+ k-surviving n-eliminated) k-raw)) 0 (if (or (> forced-winner-valid 1) (> gpu-skipped 1)) 0 (if (and (= k-surviving 0) (not (= forced-winner-valid 0))) 0 (if (and (>= k-surviving 2) (not (= forced-winner-valid 0))) 0 (if (= gpu-skipped 1) (if (>= k-surviving 2) 0 (if (and (= k-surviving 1) (not (= forced-winner-valid 1))) 0 1)) 1))))))))

(def (c-kont-idwr-smp-amb-admitted n-workers ordered-merge amb-depth live-ssm-slots max-ssm-budget cart-spine-verified)
  (if (or (= n-workers 0) (> n-workers 64) (not (= ordered-merge 1)) (= amb-depth 0) (> amb-depth 32) (= max-ssm-budget 0) (> max-ssm-budget 2) (> live-ssm-slots max-ssm-budget) (not (= cart-spine-verified 1))) 0 1))

(def (c-kont-idwr-actor-coalesce-admitted batch-m same-scope same-domain max-batch-m reply-count)
  (if (or (= max-batch-m 0) (> max-batch-m 16) (= batch-m 0) (> batch-m max-batch-m) (not (= same-scope 1)) (not (= same-domain 1)) (not (= reply-count batch-m))) 0 1))

(def (c-kont-idwr-consolidate-admitted n-oracles all-passed req-domain target-domain digest-sealed atomic-commit)
  (if (or (= n-oracles 0) (> n-oracles 16) (not (= all-passed 1)) (= req-domain 0) (= target-domain 0) (not (= req-domain target-domain)) (not (= digest-sealed 1)) (not (= atomic-commit 1))) 0 1))

(def (c-kont-idwr-triplane-tx-admitted tx-committed all-oracles-passed pack-restore-syscalls pack-domain-matched pack-retracted files-mutated files-digest-exact cdcl-clauses-before cdcl-clauses-after)
  (if (or (= files-mutated 0) (> files-mutated 64)) 0 (if (not (= pack-domain-matched 1)) 0 (if (< cdcl-clauses-after cdcl-clauses-before) 0 (if (not (= pack-retracted 0)) 0 (if (and (= tx-committed 0) (not (= pack-restore-syscalls 0))) 0 (if (not (= tx-committed 0)) (if (not (= all-oracles-passed 1)) 0 (if (not (= files-digest-exact files-mutated)) 0 1)) (if (not (= files-digest-exact files-mutated)) 0 1))))))))

(def (c-kont-idwr-residency-coevo-admitted metal-working-set-mb os-floor-mb active-resident-mb nested-depth savepoint-depth-after-unwind cross-layer-files-exact cross-layer-files-mutated remote-rpc-proc-isolated)
  (if (or (< metal-working-set-mb 4096) (< os-floor-mb 5120) (> remote-rpc-proc-isolated 1) (= active-resident-mb 0) (> active-resident-mb metal-working-set-mb) (= nested-depth 0) (> nested-depth 8) (= cross-layer-files-mutated 0) (> cross-layer-files-mutated 64) (>= savepoint-depth-after-unwind nested-depth) (not (= cross-layer-files-exact cross-layer-files-mutated))) 0 1))

(def (c-kont-idwr-sparse-pager-admitted active-big-models virtual-mmap-mb spine-mb hot-expert-cap-mb ple-cap-mb measured-rss-mb target-rss-cap-mb zero-cache-reclaim-enabled)
  (if (or (> active-big-models 1) (= virtual-mmap-mb 0) (< virtual-mmap-mb spine-mb) (< target-rss-cap-mb 512) (> target-rss-cap-mb 8192) (> spine-mb target-rss-cap-mb) (> (+ (+ spine-mb hot-expert-cap-mb) ple-cap-mb) target-rss-cap-mb) (> measured-rss-mb target-rss-cap-mb) (and (> virtual-mmap-mb target-rss-cap-mb) (not (= zero-cache-reclaim-enabled 1)))) 0 1))

(def (c-kont-idwr-pingpong-admitted active-big-models ping-pong-slots producer-slot consumer-slot nocache-bytes-nocopy l1-used-mb l1-cap-mb)
  (if (or (> active-big-models 1) (not (= ping-pong-slots 2)) (>= producer-slot 2) (>= consumer-slot 2) (= producer-slot consumer-slot) (not (= nocache-bytes-nocopy 1)) (< l1-cap-mb 64) (> l1-cap-mb 1024) (> l1-used-mb l1-cap-mb)) 0 1))

(def (c-kont-idwr-metal-moe-admitted active-big-models gpu-slot io-slot vpt-active-bank vpt-staging-bank slot-used-bytes slot-cap-bytes markov-hit-pct nan-inf-count)
  (if (or (> active-big-models 1) (>= gpu-slot 2) (>= io-slot 2) (= gpu-slot io-slot) (>= vpt-active-bank 2) (>= vpt-staging-bank 2) (= vpt-active-bank vpt-staging-bank) (< slot-cap-bytes (* (* 16 1024) 1024)) (= slot-used-bytes 0) (> slot-used-bytes slot-cap-bytes) (> markov-hit-pct 100) (not (= nan-inf-count 0))) 0 1))

(def (c-kont-idwr-slab-fused-admitted active-big-models n-strata l1-slab-stratum-id fused-layers cmd-buffers-used l1-hit-memcpy-bytes slab-used-slots slab-cap-slots journal-domain-match journal-seal-ok)
  (if (or (> active-big-models 1) (< n-strata 3) (< l1-slab-stratum-id 2) (>= l1-slab-stratum-id n-strata) (= fused-layers 0) (> fused-layers 64) (= cmd-buffers-used 0) (> cmd-buffers-used fused-layers) (not (= l1-hit-memcpy-bytes 0)) (< slab-cap-slots 16) (> slab-used-slots slab-cap-slots) (not (= journal-domain-match 1)) (not (= journal-seal-ok 1))) 0 1))

(def (c-kont-idwr-sliding-win-admitted active-big-models total-layers win-layers gpu-win-bank io-win-bank win-expert-slots half-slab-cap-slots total-cmd-buffers rss-mb budget-mb nan-inf-count)
  (if (> active-big-models 1) 0 (if (or (< total-layers 8) (> total-layers 64)) 0 (if (or (= win-layers 0) (> win-layers total-layers)) 0 (if (or (>= gpu-win-bank 2) (>= io-win-bank 2)) 0 (if (= gpu-win-bank io-win-bank) 0 (if (or (= half-slab-cap-slots 0) (= win-expert-slots 0)) 0 (if (> win-expert-slots half-slab-cap-slots) 0 (let ((max-cbs (quotient (- (+ total-layers win-layers) 1) win-layers))) (if (or (= total-cmd-buffers 0) (> total-cmd-buffers max-cbs)) 0 (if (or (< budget-mb 512) (> budget-mb 6144) (> rss-mb budget-mb)) 0 (if (not (= nan-inf-count 0)) 0 1))))))))))))

(def (c-kont-idwr-remote-hotswap-admitted coord-gpu-mb worker-active-big-models prev-unloaded-before-load rpc-opcode rpc-seq-match rpc-status-ok worker-rss-after-swap-mb budget-mb nan-inf-count)
  (if (or (not (= coord-gpu-mb 0)) (> worker-active-big-models 1) (not (= prev-unloaded-before-load 1)) (< rpc-opcode 17) (> rpc-opcode 20) (not (= rpc-seq-match 1)) (not (= rpc-status-ok 1)) (< budget-mb 512) (> budget-mb 6144) (> worker-rss-after-swap-mb budget-mb) (not (= nan-inf-count 0))) 0 1))

(def (c-kont-idwr-vm-reclaim-route-admitted mmap-anon-direct rss-before-unload-mb rss-after-unload-mb min-reclaim-mb desktop-pressure-high chosen-mode chosen-slab-mb worker-active-big-models coord-gpu-mb nan-inf-count)
  (if (or (not (= mmap-anon-direct 1)) (> rss-after-unload-mb rss-before-unload-mb) (< (- rss-before-unload-mb rss-after-unload-mb) min-reclaim-mb) (> desktop-pressure-high 1) (> chosen-mode 1) (and (= desktop-pressure-high 1) (or (not (= chosen-mode 0)) (> chosen-slab-mb 320))) (< chosen-slab-mb 128) (> chosen-slab-mb 1024) (> worker-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= nan-inf-count 0))) 0 1))

(def (c-kont-idwr-kernel-gov-admitted total-ram-mb avail-ram-mb kernel-pressure-level min-desktop-headroom-mb governor-throttle-high chosen-mode chosen-slab-mb active-big-models nan-inf-count)
  (if (or (< total-ram-mb 8192) (> avail-ram-mb total-ram-mb)) 0 (if (and (not (= kernel-pressure-level 1)) (not (= kernel-pressure-level 2)) (not (= kernel-pressure-level 4))) 0 (if (or (< min-desktop-headroom-mb 4096) (> min-desktop-headroom-mb 16384)) 0 (if (or (> governor-throttle-high 1) (> chosen-mode 1)) 0 (if (or (< chosen-slab-mb 128) (> chosen-slab-mb 1024)) 0 (let ((must-throttle (if (or (>= kernel-pressure-level 2) (< avail-ram-mb min-desktop-headroom-mb)) 1 0))) (if (and (= must-throttle 1) (not (= governor-throttle-high 1))) 0 (if (and (= governor-throttle-high 1) (or (not (= chosen-mode 0)) (> chosen-slab-mb 320))) 0 (if (and (= governor-throttle-high 0) (> (+ chosen-slab-mb min-desktop-headroom-mb) avail-ram-mb)) 0 (if (or (> active-big-models 1) (not (= nan-inf-count 0))) 0 1)))))))))))

(def (c-kont-idwr-unified-e2e-admitted active-big-models coord-gpu-mb openjev-routed-ok ple-required ple-lookup-ok ple-row-bytes moe-layers-ran moe-nan-inf governor-ok worker-rss-mb budget-mb)
  (if (or (> active-big-models 1) (not (= coord-gpu-mb 0)) (not (= openjev-routed-ok 1)) (> ple-required 1) (and (= ple-required 1) (or (not (= ple-lookup-ok 1)) (< ple-row-bytes 64) (> ple-row-bytes 4096))) (< moe-layers-ran 30) (> moe-layers-ran 64) (not (= moe-nan-inf 0)) (not (= governor-ok 1)) (< budget-mb 512) (> budget-mb 6144) (> worker-rss-mb budget-mb)) 0 1))

(def (c-kont-idwr-epoch-burst-admitted epoch-tokens tokens-generated openjev-calls active-big-models coord-gpu-mb ple-required ple-lookups ple-ok gov-checks nan-inf peak-rss-mb budget-mb)
  (if (or (< epoch-tokens 1) (> epoch-tokens 64) (< tokens-generated 1) (> tokens-generated epoch-tokens) (not (= openjev-calls 1)) (> active-big-models 1) (not (= coord-gpu-mb 0)) (> ple-required 1) (and (= ple-required 1) (or (not (= ple-lookups tokens-generated)) (not (= ple-ok 1)))) (< gov-checks 1) (not (= nan-inf 0)) (< budget-mb 512) (> budget-mb 6144) (> peak-rss-mb budget-mb)) 0 1))

(def (c-kont-idwr-preemptible-handoff-admitted target-tokens epoch1-tokens epoch2-tokens epoch1-early-stopped cursor-matched epoch1-mode epoch2-mode epoch2-slab-mb handoff-reclaimed-mb coord-gpu-mb active-big-models total-nan-inf)
  (if (or (< target-tokens 2) (> target-tokens 128) (< epoch1-tokens 1)) 0 (if (or (> epoch1-early-stopped 1) (not (= coord-gpu-mb 0)) (> active-big-models 1) (not (= total-nan-inf 0))) 0 (if (not (= (+ epoch1-tokens epoch2-tokens) target-tokens)) 0 (if (= epoch1-early-stopped 1) (if (< epoch2-tokens 1) 0 (if (not (= cursor-matched 1)) 0 (if (or (not (= epoch1-mode 1)) (not (= epoch2-mode 0)) (> epoch2-slab-mb 320) (< handoff-reclaimed-mb 200)) 0 1))) (if (not (= epoch2-tokens 0)) 0 1))))))

(def (c-kont-idwr-delimited-control-admitted native-prompt-runtime oneshot-suspends multishot-promoted fork-branches-run max-active-big-models tool-park-active-big tool-park-reclaimed-mb commit-barrier-enforced coord-gpu-mb total-nan-inf)
  (if (or (not (= native-prompt-runtime 1)) (< oneshot-suspends 1) (not (= multishot-promoted 1)) (< fork-branches-run 2) (> fork-branches-run 8) (> max-active-big-models 1) (not (= tool-park-active-big 0)) (< tool-park-reclaimed-mb 300) (not (= commit-barrier-enforced 1)) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-resilient-pruned-admitted worker-crashes-injected worker-crashes-recovered continuation-resumed-ok branches-explored branches-pruned tokens-saved-by-pruning max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< worker-crashes-injected 1) (> worker-crashes-injected 8) (not (= worker-crashes-recovered worker-crashes-injected)) (not (= continuation-resumed-ok 1)) (< branches-explored 3) (> branches-explored 16) (< branches-pruned 1) (>= branches-pruned branches-explored) (< tokens-saved-by-pruning 4) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-portable-ckpt-admitted seal-verified tamper-rejected hibernated-worker-exited hibernated-worker-rss-mb resumed-new-pid cursor-exact-match target-tokens pre-tokens post-tokens max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< target-tokens 2) (> target-tokens 128) (< pre-tokens 1) (< post-tokens 1) (not (= seal-verified 1)) (not (= tamper-rejected 1)) (not (= hibernated-worker-exited 1)) (not (= hibernated-worker-rss-mb 0)) (not (= resumed-new-pid 1)) (not (= cursor-exact-match 1)) (not (= (+ pre-tokens post-tokens) target-tokens)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-desktop-cli-admitted commands-executed fork-cmd-ok park-cmd-ok hibernate-cmd-ok resume-cmd-ok max-active-big-models coord-gpu-mb worker-exit-zero total-nan-inf)
  (if (or (< commands-executed 5) (> commands-executed 256) (not (= fork-cmd-ok 1)) (not (= park-cmd-ok 1)) (not (= hibernate-cmd-ok 1)) (not (= resume-cmd-ok 1)) (not (= worker-exit-zero 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-streaming-emit-admitted real-gguf-vocab-size prompt-tokens-encoded tokens-generated pieces-emitted nonempty-decoded-pieces stop-abort-honored max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< real-gguf-vocab-size 32000) (> real-gguf-vocab-size 512000) (< prompt-tokens-encoded 2) (> prompt-tokens-encoded 4096) (< tokens-generated 1) (not (= pieces-emitted tokens-generated)) (< nonempty-decoded-pieces 1) (not (= stop-abort-honored 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-openai-sse-admitted health-200-ok models-200-ok sse-200-ok sse-data-chunks sse-done-sentinel commit-barrier-armed max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (not (= health-200-ok 1)) (not (= models-200-ok 1)) (not (= sse-200-ok 1)) (< sse-data-chunks 4) (> sse-data-chunks 4096) (not (= sse-done-sentinel 1)) (not (= commit-barrier-armed 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-sse-disconn-abort-admitted requested-tokens chunks-sent-before-disconnect disconnect-abort-triggered tokens-saved-by-abort server-healthy-after-disconnect max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< requested-tokens 8) (> requested-tokens 4096) (< chunks-sent-before-disconnect 1) (not (= disconnect-abort-triggered 1)) (>= chunks-sent-before-disconnect requested-tokens) (< tokens-saved-by-abort 4) (not (= server-healthy-after-disconnect 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-multiclient-serving-admitted concurrent-clients completed-clients max-in-flight-big nonstream-json-ok http-fork-ok http-hibernate-resume-ok max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< concurrent-clients 2) (> concurrent-clients 64) (not (= completed-clients concurrent-clients)) (not (= max-in-flight-big 1)) (> max-active-big-models 1) (not (= nonstream-json-ok 1)) (not (= http-fork-ok 1)) (not (= http-hibernate-resume-ok 1)) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-http-tool-loop-admitted pre-tool-chunks parked-active-big parked-reclaimed-mb tool-executed-ok post-tool-chunks sse-done-sentinel max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< pre-tool-chunks 2) (> pre-tool-chunks 1024) (not (= parked-active-big 0)) (< parked-reclaimed-mb 200) (not (= tool-executed-ok 1)) (< post-tool-chunks 2) (> post-tool-chunks 1024) (not (= sse-done-sentinel 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-http-resilient-search-admitted branches-explored branches-pruned tokens-saved-by-prune sigkill-recovered http-zero-500-ok sse-done-sentinel max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< branches-explored 3) (> branches-explored 64) (< branches-pruned 1) (>= branches-pruned branches-explored) (< tokens-saved-by-prune 4) (< sigkill-recovered 1) (not (= http-zero-500-ok 1)) (not (= sse-done-sentinel 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-http-chat-resilience-admitted sigkill-recovered chat-http-200-zero-500 chat-chunks-completed chat-done-sentinel telemetry-http-200 telemetry-reports-heal max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< chat-chunks-completed 4) (> chat-chunks-completed 4096) (< sigkill-recovered 1) (not (= chat-http-200-zero-500 1)) (not (= chat-done-sentinel 1)) (not (= telemetry-http-200 1)) (not (= telemetry-reports-heal 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-session-rewind-admitted sessions-tracked turns-before-rewind rewind-target-turn seal-verified cursor-exact-match cross-model-branch-ok max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< sessions-tracked 2) (> sessions-tracked 256) (< turns-before-rewind 2) (< rewind-target-turn 1) (>= rewind-target-turn turns-before-rewind) (not (= seal-verified 1)) (not (= cursor-exact-match 1)) (not (= cross-model-branch-ok 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-session-persist-admitted turns-persisted tamper-rejected reload-seal-verified cross-pid-resumed rewind-cursor-match cross-model-branch-ok max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< turns-persisted 2) (> turns-persisted 4096) (not (= tamper-rejected 1)) (not (= reload-seal-verified 1)) (not (= cross-pid-resumed 1)) (not (= rewind-cursor-match 1)) (not (= cross-model-branch-ok 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-session-dag-branch-admitted branch-count source-turns-preserved fork-seal-verified fork-cursor-match checkout-switch-ok tree-query-ok max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< branch-count 2) (> branch-count 64) (not (= source-turns-preserved 1)) (not (= fork-seal-verified 1)) (not (= fork-cursor-match 1)) (not (= checkout-switch-ok 1)) (not (= tree-query-ok 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-session-dag-merge-admitted compare-ok lca-turn dual-seals-verified self-merge-rejected merge-parent-recorded merge-synthesis-tokens max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< lca-turn 1) (> lca-turn 4096) (not (= compare-ok 1)) (not (= dual-seals-verified 1)) (not (= self-merge-rejected 1)) (not (= merge-parent-recorded 1)) (< merge-synthesis-tokens 4) (> merge-synthesis-tokens 4096) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-cli-dag-workflow-admitted dag-cmds-executed branch-ok checkout-ok compare-merge-ok save-load-ok max-active-big-models coord-gpu-mb worker-exit-zero total-nan-inf)
  (if (or (< dag-cmds-executed 6) (> dag-cmds-executed 4096) (not (= branch-ok 1)) (not (= checkout-ok 1)) (not (= compare-merge-ok 1)) (not (= save-load-ok 1)) (not (= worker-exit-zero 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-pruned-dag-automerge-admitted branches-explored branches-pruned tokens-saved-by-prune sigkill-recovered winner-merged-ok sse-done-sentinel max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< branches-explored 3) (> branches-explored 64) (< branches-pruned 1) (>= branches-pruned branches-explored) (< tokens-saved-by-prune 4) (< sigkill-recovered 1) (not (= winner-merged-ok 1)) (not (= sse-done-sentinel 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-epistemic-judge-admitted prune-threshold-milli pruned-branch-conf-milli winner-branch-conf-milli adaptive-pruned-count tokens-saved-by-judge winner-merged-ok max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< prune-threshold-milli 100) (> prune-threshold-milli 950) (>= pruned-branch-conf-milli prune-threshold-milli) (< winner-branch-conf-milli prune-threshold-milli) (<= winner-branch-conf-milli pruned-branch-conf-milli) (> winner-branch-conf-milli 1000) (< adaptive-pruned-count 1) (< tokens-saved-by-judge 4) (not (= winner-merged-ok 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-verified-park-merge-admitted candidates-verified failed-pruned-count parked-active-big parked-reclaimed-mb winner-verified-merged all-fail-rejected-ok max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< candidates-verified 2) (> candidates-verified 64) (not (= parked-active-big 0)) (< parked-reclaimed-mb 256) (< failed-pruned-count 1) (>= failed-pruned-count candidates-verified) (not (= all-fail-rejected-ok 1)) (not (= winner-verified-merged 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-formal-oracle-merge-admitted subprocess-oracles-run oracle-exit-zero-passed oracle-rejected-pruned parked-active-big parked-reclaimed-mb allowlist-enforced max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< subprocess-oracles-run 2) (> subprocess-oracles-run 64) (< oracle-exit-zero-passed 1) (< oracle-rejected-pruned 1) (> (+ oracle-exit-zero-passed oracle-rejected-pruned) subprocess-oracles-run) (not (= parked-active-big 0)) (< parked-reclaimed-mb 256) (not (= allowlist-enforced 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-dual-formal-oracle-admitted sysml-subprocs-run cbmc-subprocs-run dual-passed-count failed-pruned-count parked-active-big parked-reclaimed-mb max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< dual-passed-count 1) (> dual-passed-count 64) (< failed-pruned-count 1) (> failed-pruned-count 64) (< sysml-subprocs-run 2) (> sysml-subprocs-run 64) (> (+ dual-passed-count failed-pruned-count) sysml-subprocs-run) (< cbmc-subprocs-run 2) (> cbmc-subprocs-run 64) (> (+ dual-passed-count failed-pruned-count) cbmc-subprocs-run) (not (= parked-active-big 0)) (< parked-reclaimed-mb 256) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-proof-carrying-dag-admitted dual-proof-sealed sse-events-emitted sse-done-ok disk-reload-cert-verified cert-tamper-rejected parked-active-big max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (not (= dual-proof-sealed 1)) (not (= disk-reload-cert-verified 1)) (not (= cert-tamper-rejected 1)) (< sse-events-emitted 3) (> sse-events-emitted 256) (not (= sse-done-ok 1)) (not (= parked-active-big 0)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-proof-merkle-dag-admitted scc-acyclic merkle-audit-valid verified-cuts-in-chain proof-cache-hits dirty-cone-dropped rollback-cert-preserved max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (not (= scc-acyclic 1)) (not (= merkle-audit-valid 1)) (< verified-cuts-in-chain 2) (> verified-cuts-in-chain 256) (< proof-cache-hits 1) (> proof-cache-hits 256) (< dirty-cone-dropped 1) (> dirty-cone-dropped 256) (not (= rollback-cert-preserved 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-persistent-proof-sched-admitted cache-cross-pid-reloaded cache-tamper-rejected cross-pid-cache-hits cycle-detected-and-broken post-break-acyclic critical-path-tasks-exec max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (not (= cache-cross-pid-reloaded 1)) (< cross-pid-cache-hits 1) (> cross-pid-cache-hits 256) (not (= cache-tamper-rejected 1)) (< cycle-detected-and-broken 1) (> cycle-detected-and-broken 256) (not (= post-break-acyclic 1)) (< critical-path-tasks-exec 2) (> critical-path-tasks-exec 256) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-verified-workflow-admitted cycle-broken-acyclic verified-steps-sealed auto-rollback-triggered dirty-cone-healed final-merkle-cert-ok sse-frames-and-done max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (not (= cycle-broken-acyclic 1)) (< verified-steps-sealed 1) (> verified-steps-sealed 64) (not (= auto-rollback-triggered 1)) (< dirty-cone-healed 1) (> dirty-cone-healed 64) (not (= final-merkle-cert-ok 1)) (not (= sse-frames-and-done 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-resilient-wf-diff-admitted sigkill-recovered workflow-autohealed-ok witness-diff-identical-ok witness-diff-diverged-count tampered-snapshot-rejected zero-http-500 max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< sigkill-recovered 1) (> sigkill-recovered 32) (not (= workflow-autohealed-ok 1)) (not (= zero-http-500 1)) (not (= witness-diff-identical-ok 1)) (< witness-diff-diverged-count 1) (> witness-diff-diverged-count 256) (not (= tampered-snapshot-rejected 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-incremental-reverify-admitted dirty-cone-nodes clean-nodes-preserved witness-patch-exact reverified-cert-ok invalid-seed-rejected sse-frames-and-done max-active-big-models coord-gpu-mb total-nan-inf)
  (if (or (< dirty-cone-nodes 1) (> dirty-cone-nodes 256) (not (= invalid-seed-rejected 1)) (not (= witness-patch-exact 1)) (not (= reverified-cert-ok 1)) (< clean-nodes-preserved 1) (> clean-nodes-preserved 256) (not (= sse-frames-and-done 1)) (> max-active-big-models 1) (not (= coord-gpu-mb 0)) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-zerocopy-file-moe-admitted anon-slab-bytes cpu-copy-bytes micro-peak-phys-mb micro-peak-mtl-mb full-file-1cb-ok parity-rel-ppm layers-executed max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (= micro-peak-phys-mb 0) (> micro-peak-phys-mb 384) (= micro-peak-mtl-mb 0) (> micro-peak-mtl-mb 96) (not (= full-file-1cb-ok 1)) (> parity-rel-ppm 100) (< layers-executed 30) (> layers-executed 64) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-zerocopy-async-ring-admitted anon-slab-bytes cpu-copy-bytes async-peak-mtl-mb async-faster-than-sync adaptive-downshift-ok parity-rel-ppm layers-executed max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (= async-peak-mtl-mb 0) (> async-peak-mtl-mb 96) (not (= async-faster-than-sync 1)) (not (= adaptive-downshift-ok 1)) (> parity-rel-ppm 100) (< layers-executed 30) (> layers-executed 64) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-elastic-wavefront-admitted anon-slab-bytes cpu-copy-bytes peak-mtl-mb load-amortization-x pruned-slots cos-sim-milli layers-executed max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (< load-amortization-x 16) (> load-amortization-x 1024) (= pruned-slots 0) (= peak-mtl-mb 0) (> peak-mtl-mb 64) (< cos-sim-milli 900) (> cos-sim-milli 1000) (< layers-executed 30) (> layers-executed 64) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-spine-lda-admitted anon-slab-bytes cpu-copy-bytes peak-mtl-mb lda-l2-drift-milli cos-sim-milli spine-hit-pct scatter-survived-ok layers-executed max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (> lda-l2-drift-milli 35) (< cos-sim-milli 950) (> cos-sim-milli 1000) (= peak-mtl-mb 0) (> peak-mtl-mb 320) (< spine-hit-pct 50) (> spine-hit-pct 100) (not (= scatter-survived-ok 1)) (< layers-executed 30) (> layers-executed 64) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-ascent-spine-mig-admitted anon-slab-bytes cpu-copy-bytes peak-mtl-mb lean-thm16-disjoint-ok hysteresis-skips migrations-applied post-mig-spine-hit-pct post-mig-superblock-cbs max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (not (= lean-thm16-disjoint-ok 1)) (= hysteresis-skips 0) (= migrations-applied 0) (= peak-mtl-mb 0) (> peak-mtl-mb 320) (< post-mig-spine-hit-pct 90) (> post-mig-spine-hit-pct 100) (= post-mig-superblock-cbs 0) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-depth-width-admitted anon-slab-bytes cpu-copy-bytes peak-mtl-mb early-exit-layers-skipped early-exit-faster-than-full resume-prefix-recomputed resume-parity-ppm hard-query-full-depth-ok max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (= peak-mtl-mb 0) (> peak-mtl-mb 320) (= early-exit-layers-skipped 0) (not (= early-exit-faster-than-full 1)) (not (= resume-prefix-recomputed 0)) (> resume-parity-ppm 10) (not (= hard-query-full-depth-ok 1)) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-elastic-breath-head-admitted anon-slab-bytes cpu-copy-bytes mtl-2l-mb mtl-1l-mb mtl-0l-mb mtl-reexpand-mb lm-head-tile-mb lm-head-parity-ppm embd-peak-kb max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= cpu-copy-bytes 0)) (= mtl-2l-mb 0) (> mtl-2l-mb 320) (>= mtl-1l-mb mtl-2l-mb) (>= mtl-0l-mb mtl-1l-mb) (> mtl-0l-mb 48) (> mtl-reexpand-mb (+ mtl-2l-mb 8)) (= lm-head-tile-mb 0) (> lm-head-tile-mb 24) (> lm-head-parity-ppm 10) (= embd-peak-kb 0) (> embd-peak-kb 1024) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-neon-lm-head-admitted anon-slab-bytes peak-tile-mb neon-used full-vocab-argmax-exact-match wavefront-speedup-x shortlist-wall-ms shortlist-argmax-exact-match max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (= peak-tile-mb 0) (> peak-tile-mb 24) (not (= neon-used 1)) (not (= full-vocab-argmax-exact-match 1)) (< wavefront-speedup-x 20) (= shortlist-wall-ms 0) (> shortlist-wall-ms 50) (not (= shortlist-argmax-exact-match 1)) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-e2e-4d-pipeline-admitted anon-slab-bytes peak-mtl-mb peak-lm-tile-mb prompt-tokens-encoded decoded-tokens-nonempty early-exit-layers-skipped ascent-lean-thm16-ok breathing-leak-mb max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (= peak-mtl-mb 0) (> peak-mtl-mb 320) (= peak-lm-tile-mb 0) (> peak-lm-tile-mb 24) (= prompt-tokens-encoded 0) (= decoded-tokens-nonempty 0) (= early-exit-layers-skipped 0) (not (= ascent-lean-thm16-ok 1)) (> breathing-leak-mb 8) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-zc-dense-router-admitted anon-slab-bytes total-dense-mb peak-layer-dense-mb dense-compression-x real-router-layers real-shexp-executed full-model-working-set-mb max-active-big-models total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (= peak-layer-dense-mb 0) (> peak-layer-dense-mb 96) (< dense-compression-x 15) (< total-dense-mb 500) (< real-router-layers 30) (> real-router-layers 64) (not (= real-shexp-executed 1)) (= full-model-working-set-mb 0) (> full-model-working-set-mb 320) (> max-active-big-models 1) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-cegar-cbf-admitted anon-slab-bytes full-wave-tokens cegar-dirty-slots clean-freeze-ppm dirty-parity-ppm cold-load-reduction-pct lyapunov-gate-checked co-resident-big-models cbf-barrier-limit-mb dual-mtl-alloc-mb dual-phys-footprint-mb darwin-headroom-mb total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (= full-wave-tokens 0) (= cegar-dirty-slots 0) (>= cegar-dirty-slots full-wave-tokens) (not (= clean-freeze-ppm 0)) (> dirty-parity-ppm 10) (< cold-load-reduction-pct 50) (not (= lyapunov-gate-checked 1)) (< co-resident-big-models 2) (= cbf-barrier-limit-mb 0) (> cbf-barrier-limit-mb 1024) (= dual-mtl-alloc-mb 0) (> dual-mtl-alloc-mb cbf-barrier-limit-mb) (= dual-phys-footprint-mb 0) (> dual-phys-footprint-mb cbf-barrier-limit-mb) (< darwin-headroom-mb 4096) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-bitplane-5d-admitted anon-slab-bytes os-page-aligned-16k lossless-size-exact plane1-mapped-in-coarse plane0-page-saving-pct plane0-recompute-ops plane0-cosine-milli upgraded-parity-ppm cegar-dirty-slots full-wave-tokens total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (not (= os-page-aligned-16k 1)) (not (= lossless-size-exact 1)) (not (= plane1-mapped-in-coarse 0)) (< plane0-page-saving-pct 40) (not (= plane0-recompute-ops 0)) (= full-wave-tokens 0) (= cegar-dirty-slots 0) (>= cegar-dirty-slots full-wave-tokens) (< plane0-cosine-milli 850) (> upgraded-parity-ppm 5) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-predictive-5d-admitted anon-slab-bytes lookahead-layers mincore-after-prefetch-pct evicted-cold-pages topk-plane1-io-saving-pct plane0-recompute-ops exact-argmax-matched full-wave-tokens top1-logit-parity-ppm total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (< lookahead-layers 2) (< mincore-after-prefetch-pct 90) (= evicted-cold-pages 0) (< topk-plane1-io-saving-pct 85) (not (= plane0-recompute-ops 0)) (= full-wave-tokens 0) (not (= exact-argmax-matched full-wave-tokens)) (> top1-logit-parity-ppm 5) (not (= total-nan-inf 0))) 0 1))

(def (c-kont-idwr-spectral-8d-admitted anon-slab-bytes ortho-err-ppm coeff-compression-x manifold-cold-bytes-touched manifold-cosine-milli manifold-recompute-ops upgraded-parity-ppm cegar-dirty-slots full-wave-tokens total-nan-inf)
  (if (or (not (= anon-slab-bytes 0)) (> ortho-err-ppm 10) (< coeff-compression-x 10) (not (= manifold-cold-bytes-touched 0)) (< manifold-cosine-milli 800) (not (= manifold-recompute-ops 0)) (> upgraded-parity-ppm 5) (= full-wave-tokens 0) (= cegar-dirty-slots 0) (>= cegar-dirty-slots full-wave-tokens) (not (= total-nan-inf 0))) 0 1))

;;; ----------------------------------------------------------------------------
;;; Pure-Scheme Stdlib & 4-Domain Capability-Sidecar Dispatch Adapters
;;; (Eliminates 10 redundant per-function C FFI shims: sha256, phys-footprint,
;;;  darwin-vm-probe, pack-lock-release, and 6 POSIX signal shims.)
;;; ----------------------------------------------------------------------------
(export
  c-kont-idwr-sha256-hex
  c-kont-idwr-phys-footprint-kb
  c-kont-idwr-darwin-vm-pressure-probe
  c-kont-idwr-pack-lock-release
  c-kont-idwr-signal-install-stop-handlers
  c-kont-idwr-signal-stop-requested
  c-kont-idwr-signal-reset
  c-kont-idwr-signal-raise-self
  c-kont-idwr-signal-install-reload-handler
  c-kont-idwr-signal-reload-consume)

(def +idwr-hex-chars+
  (u8vector 48 49 50 51 52 53 54 55 56 57 97 98 99 100 101 102))

(def (c-kont-idwr-sha256-hex str out-u8)
  (if (not (and (string? str) (u8vector? out-u8) (>= (u8vector-length out-u8) 64)))
    0
    (let ((dig (sha256 (string->bytes str))))
      (let lp ((i 0))
        (when (< i 32)
          (let ((b (u8vector-ref dig i)))
            (u8vector-set! out-u8 (* i 2)       (u8vector-ref +idwr-hex-chars+ (fxarithmetic-shift-right b 4)))
            (u8vector-set! out-u8 (+ (* i 2) 1) (u8vector-ref +idwr-hex-chars+ (fxand b 15)))
            (lp (+ i 1)))))
      1)))

(def (c-kont-idwr-phys-footprint-kb)
  (let ((u8 (make-u64vector 8 0)))
    (if (= 1 (c-kont-idwr-sidecar-cap-query 1 2 0 u8))
      (u64vector-ref u8 0)
      0)))

(def (c-kont-idwr-darwin-vm-pressure-probe min-headroom-mb out-u32)
  (if (not (and (u32vector? out-u32) (>= (u32vector-length out-u32) 5)))
    0
    (let ((u8 (make-u64vector 8 0)))
      (if (= 1 (c-kont-idwr-sidecar-cap-query 1 1 min-headroom-mb u8))
        (begin
          (u32vector-set! out-u32 0 (u64vector-ref u8 0))
          (u32vector-set! out-u32 1 (u64vector-ref u8 1))
          (u32vector-set! out-u32 2 (u64vector-ref u8 2))
          (u32vector-set! out-u32 3 (u64vector-ref u8 3))
          (u32vector-set! out-u32 4 (u64vector-ref u8 4))
          1)
        0))))

(def (c-kont-idwr-pack-lock-release fd)
  (when (>= fd 0)
    (let ((u8 (make-u64vector 8 0)))
      (c-kont-idwr-sidecar-cap-query 2 5 fd u8)))
  (void))

(def (c-kont-idwr-signal-install-stop-handlers)
  (let ((u8 (make-u64vector 8 0)))
    (c-kont-idwr-sidecar-cap-query 1 6 0 u8)))

(def (c-kont-idwr-signal-stop-requested)
  (let ((u8 (make-u64vector 8 0)))
    (if (= 1 (c-kont-idwr-sidecar-cap-query 1 7 0 u8))
      (u64vector-ref u8 0)
      0)))

(def (c-kont-idwr-signal-reset)
  (let ((u8 (make-u64vector 8 0)))
    (c-kont-idwr-sidecar-cap-query 1 8 0 u8))
  (void))

(def (c-kont-idwr-signal-raise-self sig)
  (let ((u8 (make-u64vector 8 0)))
    (c-kont-idwr-sidecar-cap-query 1 9 sig u8)))

(def (c-kont-idwr-signal-install-reload-handler)
  (let ((u8 (make-u64vector 8 0)))
    (c-kont-idwr-sidecar-cap-query 1 10 0 u8)))

(def (c-kont-idwr-signal-reload-consume)
  (let ((u8 (make-u64vector 8 0)))
    (if (= 1 (c-kont-idwr-sidecar-cap-query 1 11 0 u8))
      (u64vector-ref u8 0)
      0)))
