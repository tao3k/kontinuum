;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +jacobi-lookahead)`.
;;; Exposes zero-extra-pass disjoint parallel Jacobi lookahead planning,
;;; hardware zero-blit capacity conservation, zero-extra-expert-DRAM MoE
;;; confinement, online break-even ROI gating, and pluggable sub-ms draft
;;; lookahead slots so serving layers invoke DecodeEngine strictly as leaf callers.

(import (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
                 exact-lmhead-pruner-for-prog exact-lmhead-pruner-create
                 exact-lmhead-pruner-warmup-psos! exact-lmhead-pruner-unregister-prog!)
        (only-in "../../trace-jit-wave-coupling.ss"
                 trace-jit-wave-bridge? trace-jit-bridge-set-eos-ids!
                 trace-jit-bridge-set-cjk-flags-fn! trace-jit-bridge-flush-tail!)
        (only-in "../../epistemic-context-wave-coupling.ss"
                 create-epistemic-context-wave-bridge epistemic-context-wave-bridge?
                 epistemic-context-bridge-begin-turn!
                 epistemic-context-bridge-set-thought-delimiters!
                 epistemic-context-bridge-seed-prompt!
                 epistemic-context-bridge-seed-grounded-nodes!
                 epistemic-context-bridge-seed-focal-facts!)
        (only-in "../../dflash-config-and-taps.ss"
                 DFlashDrafterPolicy. stability-loop-evidence-sound?)
        (only-in "../../dflash-block-drafter.ss"
                 dflash-block-engine? dflash-block-engine-has-weights?
                 dflash-block-engine-max-ctx dflash-block-engine-block-size
                 dflash-block-engine-frspec-ids-bid dflash-block-engine-fr-q4gpu-bid
                 dflash-engine-fr-q6kgpu-bid dflash-engine-fr-q6kgpu-len
                 dflash-block-engine-K-fr dflash-block-engine-K-fr-draft
                 dflash-block-engine-entropy-blocked dflash-block-engine-governor-set!
                 dflash-engine-create dflash-engine-load-safetensors!
                 dflash-engine-preplan-frspec-async! dflash-engine-refresh-frspec! dflash-engine-install-tap-hook!
                 dflash-engine-on-prefill-chunk! dflash-engine-sync-prefill-context!
                 dflash-engine-sync-turn-prefill!
                 dflash-engine-reset! dflash-engine-clear-telemetry!
                 dflash-engine-rollback-ctx! dflash-engine-propose-tree!
                 dflash-engine-sample-tap-hamming-dist! dflash-engine-veto-periodic-loop!
                 dflash-effective-post-chunk-window
                 dflash-frspec-async-plan-admissible?
                 dflash-shortlist-prewarm-admissible?
                 focal-facts-async-defer-admissible?
                 dflash-engine-stats)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 postwave-entropy-poll-required?)
        (only-in "decode-optimality-policy.ss" shannon-bpat-greedy-sensor-poll-rows)
        "types.ss"
        "engine.ss"
        "device-driver.ss"
        "collapse-frontier-cache.ss"
        "suffix-tree-drafter.ss"
        "tree-grammar-driver.ss")

(export DecodeJacobiLookaheadExports
        EnableDecodeJacobiLookahead)

(def DecodeJacobiLookaheadExports
  (.o (feature := 'decode-disjoint-parallel-jacobi-lookahead)
      (implementation := 'decode-zero-extra-pass-jacobi-roi-and-moe-reuse-engine)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/interface)
      (jacobi-lookahead-engine := DisjointJacobiLookaheadEngine.)
      (serial-self-draft-dominated? := serial-self-draft-dominated?)
      (tree-beats-baseline? := zero-extra-pass-tree-beats-baseline?)
      (hardware-zero-blit-cap := jacobi-hardware-zero-blit-cap)
      (slot-committable? := jacobi-slot-committable?)
      (apply-disjoint-commit! := apply-disjoint-wave-commit!)
      (verify-plan-invariants := verify-disjoint-plan-invariants)
      (dedup-experts := dedup-expert-ids)
      (confine-lookahead-experts := confine-lookahead-experts-to-verification-union)
      (moe-wave-beats-baseline? := jacobi-moe-wave-beats-baseline?)
      (make-ngram-pool := make-jacobi-ngram-pool-empty)
      (ngram-pool-insert! := jacobi-ngram-pool-insert!)
      (ngram-pool-probe! := jacobi-ngram-pool-probe!)
      (ngram-pool-reset! := jacobi-ngram-pool-reset!)
      (make-sub-ms-slot := make-closure-sub-ms-draft-slot-iface)
      (create-planner := create-jacobi-lookahead-planner)
      (make-planner-iface := make-jacobi-lookahead-planner-iface)
      (plan-disjoint-wave! := jacobi-plan-disjoint-wave!)
      (observe-wave-outcome! := jacobi-observe-wave-outcome!)
      (roi-snapshot := jacobi-planner-roi-snapshot)
      (reset-planner! := jacobi-planner-reset!)
      (attach-sub-ms-slot! := jacobi-planner-attach-sub-ms-slot!)
      (set-b1-presync-fn! := jacobi-planner-set-b1-presync-fn!)
      (device-set-b1-presync-fn! := jacobi-device-set-b1-presync-fn!)
      (device-set-b1-cooldown-stash-fn! := jacobi-device-set-b1-cooldown-stash-fn!)
      (device-set-non-mtp-postsync-fn! := jacobi-device-set-non-mtp-postsync-fn!)
      (device-set-non-mtp-post-cooldown-stash-fn! := jacobi-device-set-non-mtp-post-cooldown-stash-fn!)
      (telemetry-snapshot := jacobi-planner-telemetry-snapshot)
      (jacobi-device-driver := JacobiDeviceDriver.)
      (create-device-driver := create-jacobi-device-driver)
      (device-seed-tokens! := jacobi-device-seed-tokens!)
      (device-observe-external! := jacobi-device-observe-external-tokens!)
      (device-draft-v! := jacobi-device-draft-v!)
      (device-exec-wave! := jacobi-device-exec-wave!)
      (device-driver-stats := jacobi-device-driver-stats)
      (epistemic-wave-driver := EpistemicWaveDriver.)
      (create-multibranch-pool := create-multi-branch-draft-pool)
      (build-multibranch-tree-v! := jacobi-build-multibranch-tree-v!)
      (create-epistemic-session := create-epistemic-wave-session)
      (pb-begin-turn! := pb-session-begin-turn!)
      (pb-seed-tokens! := pb-session-seed-tokens!)
      (pb-seed-tokens-async! := pb-session-seed-tokens-async!)
      (pb-await-seed! := pb-session-await-seed!)
      (pb-seed-sig-matches? := pb-session-seed-sig-matches?)
      (pb-attach-grammar! := pb-session-attach-grammar!)
      (pb-attach-streaming-ast! := pb-session-attach-streaming-ast!)
      (pb-try-r0-cst-reuse! := pb-session-try-r0-cst-reuse!)
      (pb-step! := pb-session-step!)
      (pb-flush! := pb-session-flush!)
      (pb-stats := pb-session-stats)
      (collapse-frontier-cache := CollapseFrontierCache.)
      (create-collapse-frontier-cache := create-collapse-frontier-cache)
      (collapse-frontier-overlap-mode := collapse-frontier-overlap-mode)
      (collapse-corpus-seed-overlap-mode := collapse-corpus-seed-overlap-mode)
      (collapse-frontier-graft-multi-aux! := collapse-frontier-graft-multi-aux!)
      (suffix-window-drafter := SuffixWindowTreeDrafter.)
      (create-suffix-drafter := create-suffix-window-drafter)
      (build-fused-r1-tree! := build-fused-r1-suffix-tree!)
      (ensure-q6k-pruner! :=
        (lambda (prog)
          (or (exact-lmhead-pruner-for-prog prog)
              (let ((np (exact-lmhead-pruner-create prog #t)))
                (when np (exact-lmhead-pruner-warmup-psos! np))
                np))))
      (unregister-pruner! := exact-lmhead-pruner-unregister-prog!)
      (trace-jit? := trace-jit-wave-bridge?)
      (trace-jit-set-eos-ids! := trace-jit-bridge-set-eos-ids!)
      (trace-jit-set-cjk-flags-fn! := trace-jit-bridge-set-cjk-flags-fn!)
      (trace-jit-flush-tail! := trace-jit-bridge-flush-tail!)
      (create-context-bridge := create-epistemic-context-wave-bridge)
      (context-bridge? := epistemic-context-wave-bridge?)
      (context-bridge-begin-turn! := epistemic-context-bridge-begin-turn!)
      (context-bridge-set-thought-delimiters! := epistemic-context-bridge-set-thought-delimiters!)
      (context-bridge-seed-prompt! := epistemic-context-bridge-seed-prompt!)
      (context-bridge-seed-grounded-nodes! := epistemic-context-bridge-seed-grounded-nodes!)
      (context-bridge-seed-focal-facts! := epistemic-context-bridge-seed-focal-facts!)
      (pb-epistemic-ctx := epistemic-wave-session-epistemic-ctx-opt)
      (pb-entropy-gov := epistemic-wave-session-entropy-gov)
      (pb-attach-dflash! := pb-session-attach-dflash!)
      (pb-attach-trace-jit! := pb-session-attach-trace-jit!)
      (pb-attach-entropy-sync! := pb-session-attach-entropy-sync!)
      (pb-attach-b1-prepare! := pb-session-attach-b1-prepare!)
      (pb-set-pre-multi-token-hook! := pb-session-set-pre-multi-token-hook!)
      (pb-set-save-snap-on-commit! :=
        (lambda (ws on?)
          (jacobi-device-set-save-snap-on-commit! (epistemic-wave-session-jdrv ws) on?)))
      (postwave-entropy-poll-required? := postwave-entropy-poll-required?)
      (pb-set-escape-directive! :=
        (lambda (ws ban-toks (ttl 1) (force-tok -1) (delta 14.0))
          (jacobi-device-set-escape-directive! (epistemic-wave-session-jdrv ws) ban-toks ttl force-tok delta)))
      (pb-set-soft-ban-toks! :=
        (lambda (ws ban-toks (delta 3.0))
          (jacobi-device-set-soft-ban-toks! (epistemic-wave-session-jdrv ws) ban-toks delta)))
      (pb-set-post-close-ban-toks! :=
        (lambda (ws ban-toks)
          (jacobi-device-set-post-close-ban-toks! (epistemic-wave-session-jdrv ws) ban-toks)))
      (pb-set-eos-exclude-toks! :=
        (lambda (ws eos-toks)
          (jacobi-device-set-eos-exclude-toks! (epistemic-wave-session-jdrv ws) eos-toks)))
      (pb-set-in-think-eos-redirect! :=
        (lambda (ws close-tok)
          (jacobi-device-set-in-think-eos-redirect! (epistemic-wave-session-jdrv ws) close-tok)))
      (pb-escape-ood-exhausted? :=
        (lambda (ws)
          (jacobi-device-escape-ood-exhausted? (epistemic-wave-session-jdrv ws))))
      (pb-mtp-in-cooldown? :=
        (lambda (ws)
          (jacobi-device-mtp-in-cooldown? (epistemic-wave-session-jdrv ws))))
      (pb-has-sub-ms-slot? :=
        (lambda (ws)
          (and (jacobi-lookahead-planner-sub-ms-slot-opt
                 (jacobi-device-driver-planner (epistemic-wave-session-jdrv ws)))
               #t)))
      (pb-sync-sub-ms-slot! :=
        (lambda (ws slot-opt (b1-pre #f) (b1-stash #f) (non-post #f) (non-stash #f))
          (let* ((d (epistemic-wave-session-jdrv ws))
                 (p (jacobi-device-driver-planner d)))
            (jacobi-planner-attach-sub-ms-slot! p slot-opt)
            (jacobi-device-set-b1-presync-fn! d b1-pre)
            (jacobi-device-set-b1-cooldown-stash-fn! d b1-stash)
            (jacobi-device-set-non-mtp-postsync-fn! d non-post)
            (jacobi-device-set-non-mtp-post-cooldown-stash-fn! d non-stash)
            #t)))
      (greedy-sensor-poll-rows := shannon-bpat-greedy-sensor-poll-rows)
      (dual-sensor-poll-outcome := jacobi-dual-sensor-poll-outcome)
      (pb-pruner-wave-nonce :=
        (lambda (ws)
          (jacobi-device-pruner-wave-nonce (epistemic-wave-session-jdrv ws))))
      (pb-poll-pruner-margin! :=
        (lambda (ws (last-nonce 0))
          (jacobi-device-poll-pruner-margin! (epistemic-wave-session-jdrv ws) last-nonce)))
      (dflash-policy := DFlashDrafterPolicy.)
      (dflash-engine? := dflash-block-engine?)
      (dflash-has-weights? := dflash-block-engine-has-weights?)
      (dflash-max-ctx := dflash-block-engine-max-ctx)
      (dflash-block-size := dflash-block-engine-block-size)
      (dflash-frspec-ids-bid := dflash-block-engine-frspec-ids-bid)
      (dflash-fr-q4gpu-bid := dflash-block-engine-fr-q4gpu-bid)
      (dflash-fr-q6kgpu-bid := dflash-engine-fr-q6kgpu-bid)
      (dflash-fr-q6kgpu-len := dflash-engine-fr-q6kgpu-len)
      (dflash-k-fr := dflash-block-engine-K-fr)
      (dflash-k-fr-draft := dflash-block-engine-K-fr-draft)
      (dflash-entropy-blocked := dflash-block-engine-entropy-blocked)
      (dflash-set-governor! := dflash-block-engine-governor-set!)
      (dflash-create := dflash-engine-create)
      (dflash-load-safetensors! := dflash-engine-load-safetensors!)
      (dflash-preplan-frspec-async! := dflash-engine-preplan-frspec-async!)
      (dflash-refresh-frspec! := dflash-engine-refresh-frspec!)
      (dflash-install-tap-hook! := dflash-engine-install-tap-hook!)
      (dflash-on-prefill-chunk! := dflash-engine-on-prefill-chunk!)
      (dflash-sync-prefill-context! := dflash-engine-sync-prefill-context!)
      (dflash-sync-turn-prefill! := dflash-engine-sync-turn-prefill!)
      (dflash-reset! := dflash-engine-reset!)
      (dflash-clear-telemetry! := dflash-engine-clear-telemetry!)
      (dflash-rollback-ctx! := dflash-engine-rollback-ctx!)
      (dflash-propose-tree! := dflash-engine-propose-tree!)
      (dflash-sample-tap-hamming-dist! := dflash-engine-sample-tap-hamming-dist!)
      (dflash-veto-periodic-loop! := dflash-engine-veto-periodic-loop!)
      (dflash-effective-post-chunk-window := dflash-effective-post-chunk-window)
      (dflash-frspec-async-plan-admissible? := dflash-frspec-async-plan-admissible?)
      (dflash-shortlist-prewarm-admissible? := dflash-shortlist-prewarm-admissible?)
      (focal-facts-async-defer-admissible? := focal-facts-async-defer-admissible?)
      (dflash-stats := dflash-engine-stats)
      (stability-loop-evidence-sound? := stability-loop-evidence-sound?)))

(def (EnableDecodeJacobiLookahead (inherited :~ object?))
  (.o (:: self inherited)
      (jacobi-lookahead := DecodeJacobiLookaheadExports)))
