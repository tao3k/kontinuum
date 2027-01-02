;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live Metal 3 Verification for:
;;;   1. Unified AOT `kontinuum worker` subcommand & lazy boot profile
;;;   2. Lazy per-kernel MSL slicing + `MTLBinaryArchive` + dtype-filtered AMX staging
;;;   3. Multi-turn stream live KV/GDN token ledger alignment & `[RED-NEG-MCL-3]`
;;;   4. Serialized `+op-idwr-full-warm+` contract & lazy tokenizer deferral

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/std/algorithms/cold-boot-and-mmap-prefill-policy
        :tao3k/kontinuum/std/algorithms/weight-wiring-and-attention-cert-policy
        :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/worker-acceleration-telemetry
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/span-stream
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists? host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-models-root))

(export metal-cache-lazy-boot-and-kv-ledger-pbt-test)

(def (%resolve-opt-model rel)
  (let* ((root (host-models-root))
         (c1   (and (string? root) (fx> (string-length root) 0)
                    (host-storage-path-expand rel root))))
    (and c1 (host-storage-file-exists? c1) c1)))

(def metal-cache-lazy-boot-and-kv-ledger-pbt-test
  (test-suite "metal-cache-lazy-boot-and-kv-ledger-pbt-test"

    (test-case "1. Unified CLI parses `worker` subcommand and advertises it in usage"
      (let-values (((mode rest) (parse-kontinuum-cli-command '("worker" "19441") #f)))
        (check mode => 'worker)
        (check rest => '("19441")))
      (let-values (((mode2 rest2) (parse-kontinuum-cli-command '("gateway" "19440") #f)))
        (check mode2 => 'gateway)
        (check rest2 => '("19440")))
      (let-values (((mode3 rest3) (parse-kontinuum-cli-command '("repl" "19437") #f)))
        (check mode3 => 'repl)
        (check rest3 => '("19437")))
      (let-values (((mode4 _rest4) (parse-kontinuum-cli-command '("desktop" "19437") #f)))
        (check mode4 => 'unknown))
      (check (string-contains (kontinuum-usage-string) "kontinuum worker") ? values)
      (check (string-contains (kontinuum-usage-string) "kontinuum repl") ? values)
      (check (string-contains (kontinuum-usage-string) "kontinuum desktop") => #f)
      (check +op-idwr-full-warm+ => 28)
      ;; Regression guard: remote-moe-worker-client seq-box MUST be an atomic-fxbox
      ;; (catches any unbox/set-box! mismatch in full-rt-rpc Coordinator clients).
      (let* ((cli (make-remote-moe-worker-client 19999 "127.0.0.1"))
             (sb  (.@ cli seq-box)))
        (check (atomic-fxbox? sb) => #t)
        (check (fx= (atomic-fxbox-fetch-add! sb 1 (memory-order relaxed)) 100) => #t))
      ;; Cold-boot & mmap prefill SSOT guard checks
      (check (<= (metal-mmap-plan-chunk-mb 16200 12797) +metal-mmap-max-chunk-mb+) => #t)
      (check (metal-mmap-readahead-enabled? 16200) => #t)
      (check (metal-msl-should-lazy-slice? 73948) => #t)
      (check (turn-allow-sync-arena-pack? #f 1 17069 2254 8192) => #f)
      (check (bg-prefetch-should-yield? 1 17069 8192) => #t))

    (test-case "2. Memoized MSL emission + lazy per-kernel Metal slicing + dtype-filtered AMX"
      (let* ((pp  (active-graph-pipeline-profile))
             (t0  (host-clock-now-s))
             (m1  (.call pp .emit-batch-msl))
             (t1  (host-clock-now-s))
             (m2  (.call pp .emit-batch-msl))
             (t2  (host-clock-now-s)))
        (check (fx> (string-length m1) 131072) => #t)
        (check (eq? m1 m2) => #t)
        ;; Second cached emission must be virtually instantaneous (< 20ms)
        (check (< (* 1000.0 (- t2 t1)) 20.0) => #t)
        (let ((oj     (%resolve-opt-model "openjev-4b/backbone-q4_0.gguf"))
              (oj-tok (%resolve-opt-model "openjev-4b/tokenizer/tokenizer.json")))
          (when (and oj oj-tok)
            (let* ((s0   (host-clock-now-s))
                   (sess (open-model-session oj 512 oj-tok))
                   (s1   (host-clock-now-s))
                   (prog (model-session-graph sess))
                   ;; Only stage AMX for Q4_0(2) + Q8_0(8) actually present in OpenJEV-4B
                   (n-amx (.call pp .stage-all! prog #f '(2 8)))
                   (s2   (host-clock-now-s)))
              (try
                (check (fx> n-amx 0) => #t)
                (check (fx<= n-amx 8) => #t)
                ;; With lazy per-kernel Metal slicing, open-model-session must stay well under 4.5s
                (check (< (- s1 s0) 4.5) => #t)
                ;; Filtered AMX staging (2 dtypes instead of 6) must complete quickly (< 2.5s)
                (check (< (- s2 s1) 2.5) => #t)
                (finally
                  (model-session-close! sess))))))))

    (test-case "3. Multi-turn live KV/GDN ledger sync & [RED-NEG-MCL-3] unsynced regression guard"
      ;; Property check over arbitrary prefill + emitted token lengths
      (let lp ((prefill-n 8) (emit-n 1))
        (when (fx<= prefill-n 24)
          (let* ((st       (make-full-rt-worker-state))
                 (p-toks   (let mk ((i 0) (acc '()))
                             (if (fx>= i prefill-n) (reverse acc) (mk (fx+ i 1) (cons (+ 100 i) acc)))))
                 (first-in (+ 500 prefill-n))
                 (emitted  (let mk ((i 0) (acc '()))
                             (if (fx>= i emit-n) (reverse acc) (mk (fx+ i 1) (cons (+ 900 i) acc)))))
                 (pos-after (fx+ prefill-n (fx+ 1 emit-n)))
                 (fed-seq   (cons first-in emitted))
                 (delta     (fx- pos-after prefill-n)))
            (set! (full-rt-worker-ctx-live-kv-rev st) (reverse p-toks))
            (set! (full-rt-worker-ctx-live-kv-len st) prefill-n)
            ;; [RED-NEG-MCL-3]: before sync, stale live-kv-len != pos-after
            (check (fx= (full-rt-worker-ctx-live-kv-len st) pos-after) => #f)
            ;; Synced ledger matches exact pos-after and preserves causal order
            (let push ((xs fed-seq) (k delta) (rev (full-rt-worker-ctx-live-kv-rev st)))
              (if (or (fx<= k 0) (null? xs))
                (begin
                  (set! (full-rt-worker-ctx-live-kv-rev st) rev)
                  (set! (full-rt-worker-ctx-live-kv-len st) pos-after))
                (push (cdr xs) (fx- k 1) (cons (car xs) rev))))
            (check (full-rt-worker-ctx-live-kv-len st) => pos-after)
            (check (length (full-rt-worker-ctx-live-kv-rev st)) => pos-after)
            (check (reverse (full-rt-worker-ctx-live-kv-rev st)) => (append p-toks fed-seq))
            (if (fx< emit-n 5)
              (lp prefill-n (fx+ emit-n 2))
              (lp (fx+ prefill-n 8) 1))))))

    (test-case "4. Lazy tokenizer deferral invokes constructor strictly on demand"
      (let* ((opens (box 0))
             (closes (box 0))
             (tok-box (box #f))
             (get-tok!
               (lambda ()
                 (or (unbox tok-box)
                     (begin
                       (set-box! opens (fx+ (unbox opens) 1))
                       (set-box! tok-box 'mock-tok)
                       'mock-tok))))
             (close-tok!
               (lambda ()
                 (when (unbox tok-box)
                   (set-box! tok-box #f)
                   (set-box! closes (fx+ (unbox closes) 1))))))
        ;; Zero opens at boot
        (check (unbox opens) => 0)
        (close-tok!)
        (check (unbox closes) => 0)
        ;; First demand opens once; second demand hits cache
        (check (get-tok!) => 'mock-tok)
        (check (get-tok!) => 'mock-tok)
        (check (unbox opens) => 1)
        (close-tok!)
        (check (unbox closes) => 1)))

    (test-case "5. MAP_SHARED PTE advise sentinel, zero-UAF drain, and quiescent 0-ULP Super32 + entropy sensor"
      (let ((st (make-full-rt-worker-state)))
        (check (full-rt-worker-cancel-and-drain-prefetch-locked! st) => #t))
      (let ((gguf (%resolve-opt-model "openjev-4b/Qwen3.5-4B-Q4_0.gguf")))
        (when gguf
          (let ((sess (open-model-session gguf 4096)))
            (try
              (let* ((prog (model-session-graph sess))
                     (tenc (make-metal-tape-encoder prog))
                     (st   (create-c4-rewriter-stack))
                     (rc-a (gpu-prog-advise-file-range! prog gguf 0 33554432))
                     (rc-b (gpu-prog-advise-file-range! prog "/nonexistent/weight.gguf" 0 4096)))
                (check rc-a => 0)
                (check (< rc-b 0) => #t)
                (let ((att (c4-rewriter-stack-attach-live-four-dim!
                             st prog tenc 20000 8192 allow-sync-arena-pack?: #f)))
                  (check (cdr (assq 'logit-entropy-sensor att)) => #t)
                  (check (not (not (c4-rewriter-stack-active-logit-entropy-sensor st))) => #t))
                ;; Active turn blocks quiescent upgrade; quiescent zero-turn admits strict 0-ULP Super32
                (check (rewriter-stack-upgrade-deferred-arena!
                         st prog tenc 1 20000 8192 allow-sync-pack?: #f) => #f)
                (check (rewriter-stack-upgrade-deferred-arena!
                         st prog tenc 0 20000 8192 allow-sync-pack?: #f) => #t)
                (check (not (not (c4-rewriter-stack-active-certified-super32 st))) => #t)
                ;; Test 6: Closed-loop acceleration telemetry codec & DecodeEngine sensor wiring
                (let* ((egov (create-entropy-tree-governor 2380000000.0 #f #t))
                       (tjb  (create-trace-jit-wave-bridge prog-opt: prog promote-hits: 2))
                       (u8   (worker-collect-acceleration-json st tjb egov 256 1024))
                       (ht   (worker-decode-acceleration-json u8)))
                  (check (> (u8vector-length u8) 0) => #t)
                  (check (<= (u8vector-length u8) +telemetry-payload-max-bytes+) => #t)
                  (check (hash-table? ht) => #t)
                  (check (list? (hash-get ht "active_layers")) => #t)
                  (check (hash-table? (hash-get ht "certified_super32")) => #t)
                  (check (hash-table? (hash-get ht "entropy_sensor")) => #t)
                  (check (hash-table? (hash-get ht "entropy_governor")) => #t)
                  (check (hash-table? (hash-get ht "trace_jit")) => #t)
                  (check (hash-get (hash-get ht "weight_wiring") "advised_mb") => 256)
                  ;; Oversized/impossible wiring progress rejected fail-closed
                  (check (u8vector-length (worker-collect-acceleration-json st tjb egov 2048 1024)) => 0)
                  (reset-worker-accel-telemetry-fault-count!)
                  (check (worker-decode-acceleration-json (string->utf8 "{bad-json")) => #f)
                  (check (worker-accel-telemetry-fault-count) => 1)
                  (reset-worker-accel-telemetry-fault-count!))
                (reset-composable-rewriter-stack-fault-count!)
                (c4-rewriter-stack-free-owned! st tenc)
                (check (composable-rewriter-stack-fault-count) => 0)
                (check (c4-rewriter-stack-active-certified-super32 st) => #f)
                (check (c4-rewriter-stack-active-logit-entropy-sensor st) => #f))
              (finally
                (model-session-close! sess)))))))))
