;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Model Metal 3 Coherent Chat RPC Companion (`runtime/residency/features/idwr-mesh/full-rt-rpc.ss`).
;;;   Runs declarative Gerbil Scheme Top-Level Model Modules (`models/profile/registry`)
;;;   over the model-agnostic Metal platform graph interface (`kont_mtl_graph_t`)
;;;   STRICTLY inside the Worker OS process so the Coordinator holds `0 MB` GPU
;;;   memory and `active_big_models <= 1` (unload-before-load).
;;;   Supports zero-reset LCP KV+GDN multi-turn prefix reuse, adaptive residency
;;;   circuit-breaker fail-closed guards, and Span-First `'fast-abort` streaming:
;;;     - 25 (`+op-idwr-full-prefill+`): [64B header + N UTF-8 bytes turns_wire] -> [64B reply]
;;;     - 26 (`+op-idwr-full-step+`):    [64B header] -> [64B reply + M UTF-8 bytes piece]
;;;     - 27 (`+op-idwr-full-stream+`):  [64B header + turns_wire + strat] -> streaming frames

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/chat-turn-lifecycle-policy
                 full-rt-compute-async-prefetch-budget-mb)
        (only-in :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy
                 turn-release-once-next)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/models/mtl-graph/registry
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl current-enable-thinking?)
        :tao3k/kontinuum/runtime/decode/types
        (only-in :tao3k/kontinuum/runtime/decode/device-program
                 gpu-prog-pos gpu-prog-max-seq
                 gpu-program-weight-dtypes gpu-program-n-weights)
        (only-in :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
                 c4-rewriter-stack? create-c4-rewriter-stack c4-rewriter-stack-attach-live-four-dim!
                 rewriter-stack-upgrade-deferred-arena!
                 c4-rewriter-stack-active-logit-entropy-sensor c4-rewriter-stack-active-certified-super32
                 c4-rewriter-stack-active-holographic-moe-corouter c4-rewriter-stack-on-turn-reset!
                 c4-rewriter-stack-sync-hologram-after-prefill! c4-rewriter-stack-free-owned!)
        (only-in :tao3k/kontinuum/runtime/decode/entropy-certificate-bridge
                 create-entropy-certificate-bridge entropy-certificate-bridge-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate ArgmaxInvariantCert.)
        "worker-acceleration-telemetry.ss"
        "slot-tape-prewarm-bridge.ss" "slot-natural-fork-bridge.ss" "slot-collapse-nodecode-bridge.ss"
        :tao3k/kontinuum/runtime/decode/device-wave-actuator
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/runtime/decode/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/residency/features/epistemic-bridge/bridge
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        "full-rt-span-bridge.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-available-ram-bytes host-os-detailed-memory-telemetry
                 host-memory-telemetry-swap-used-mib host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists?
                 host-storage-path-expand host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  +op-idwr-full-prefill+
  +op-idwr-full-step+
  +op-idwr-full-stream+
  +op-idwr-full-warm+
  full-rt-compute-async-prefetch-budget-mb
  make-full-rt-worker-state
  full-rt-worker-close!
  full-rt-worker-active?
  full-rt-worker-evict-prefix-cache!
  full-rt-worker-prefix-stats
  full-rt-worker-handle-prefill!
  full-rt-worker-handle-step!
  full-rt-worker-handle-stream!
  full-rt-worker-handle-warm!
  remote-moe-full-prefill!
  remote-moe-full-step!
  remote-moe-full-warm!
  remote-moe-full-stream!
  open-remote-moe-full-stream!
  full-rt-rpc-io-fault-count
  reset-full-rt-rpc-io-fault-count!
  remote-moe-full-stream-next!
  remote-moe-full-stream-close!)

(def +full-rpc-magic+       #x4B4D4F45)
(def +full-rpc-frame-bytes+ 64)
(def +op-idwr-full-prefill+ 25)
(def +op-idwr-full-step+    26)
(def +op-idwr-full-stream+  27)
(def +op-idwr-full-warm+    28)
(def +stream-status-token+  10)
(def +stream-status-done+   11)

(def (%put-u32! buf idx val)
  (u8-put-u32-le! buf (* idx 4) (inexact->exact (max 0 val))))

(def (%get-u32 buf idx)
  (u8-ref-u32-le buf (* idx 4)))

(def (%enc-frame op seq status words)
  (let ((buf (make-u8vector +full-rpc-frame-bytes+ 0)))
    (%put-u32! buf 0 +full-rpc-magic+)
    (%put-u32! buf 1 op)
    (%put-u32! buf 2 seq)
    (%put-u32! buf 3 status)
    (let lp ((xs words) (i 4))
      (when (and (pair? xs) (< i 16))
        (%put-u32! buf i (car xs))
        (lp (cdr xs) (+ i 1))))
    buf))

(def (%write-frame+payload! conn hdr payload plen)
  ;; Single coalesced TCP write (zero Nagle / macOS Delayed-ACK 100ms stalls!)
  (if (or (not payload) (<= plen 0))
    (host-port-write-subu8vector! hdr 0 64 conn)
    (let ((pkt (make-u8vector (+ 64 plen) 0)))
      (subu8vector-move! hdr 0 64 pkt 0)
      (subu8vector-move! payload 0 plen pkt 64)
      (host-port-write-subu8vector! pkt 0 (+ 64 plen) conn))))

(def (%read-exact-bytes port n)
  (let ((buf (make-u8vector n 0)))
    (let lp ((got 0))
      (if (= got n)
        buf
        (let ((k (host-port-read-subu8vector! buf got n port)))
          (if (or (not (number? k)) (<= k 0)) #f (lp (+ got k))))))))

(def (%now-us) (inexact->exact (round (* (host-clock-now-s) 1000000.0))))
(def (%live-avail-ram-mb) => :fixnum
  (let ((b (host-hw-available-ram-bytes)))
    (if (and (integer? b) (> b 0)) (:- (quotient b 1048576) :fixnum) 16384)))
(def (%live-swap-pressure)
  (let ((t (host-os-detailed-memory-telemetry)))
    (values (host-memory-telemetry-swap-used-mib t) (host-memory-telemetry-kernel-pressure-level t))))
(def (%resolve-session-max-seq) => :fixnum (if (fx>= (%live-avail-ram-mb) 10240) 8192 4096))
(def %full-rt-rpc-io-faults (make-atomic-fxbox 0))
(def %full-rt-active-turns (make-atomic-fxbox 0))
(def (full-rt-rpc-io-fault-count) => :fixnum (atomic-fxbox-ref %full-rt-rpc-io-faults (memory-order acquire)))
(def (reset-full-rt-rpc-io-fault-count!) => :void (atomic-fxbox-set! %full-rt-rpc-io-faults 0 (memory-order release)) (void))

(def (%full-rt-rpc-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order acquire-release))
      (display (string-append "[full-rt-rpc] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

(def (%ensure-slot-session-locked! host (st : full-rt-worker-ctx) (slot : :fixnum) gguf close-moe-fn)
  (let ((cur-slot (full-rt-worker-ctx-active-slot st))
        (cur-rt   (full-rt-worker-ctx-rt st)))
    ;; Strict single-active-big-model invariant (`active_big <= 1`):
    ;; drain background PTE wiring and free owned rewriter stack BEFORE closing previous runtime.
    (when (or (not cur-rt) (not (fx= cur-slot slot)))
      (full-rt-worker-cancel-and-drain-prefetch-locked! st)
      (full-rt-worker-release-prefix-locked! st #f)
      (full-rt-worker-invalidate-trace-jit-locked! st)
      (set! (full-rt-worker-ctx-live-kv-rev st) '())
      (set! (full-rt-worker-ctx-live-kv-len st) 0)
      (let ((cur-c4 (full-rt-worker-ctx-c4-stack st)))
        (when (c4-rewriter-stack? cur-c4)
          (let ((tenc (and cur-rt (make-metal-tape-encoder (model-session-graph cur-rt)))))
            (%full-rt-rpc-step! "swap-c4-free" (lambda () (c4-rewriter-stack-free-owned! cur-c4 tenc))))
          (set! (full-rt-worker-ctx-c4-stack st) #f)))
      (slot-natural-fork-release-pool! (full-rt-worker-ctx-mimo-gdn-pool st))
      (set! (full-rt-worker-ctx-mimo-gdn-pool st) #f)
      (set! (full-rt-worker-ctx-actuator st) #f)
      (when cur-rt
        (%full-rt-rpc-step! "swap-session-close" (lambda () (model-session-close! cur-rt)))
        (set! (full-rt-worker-ctx-rt st) #f))
      (close-moe-fn)
      (let* ((gdir    (path-directory gguf))
             (t1      (host-storage-path-expand "tokenizer/tokenizer.json" gdir))
             (t2      (host-storage-path-expand "tokenizer.json" gdir))
             (tokp    (cond ((host-storage-file-exists? t1) t1) ((host-storage-file-exists? t2) t2) (else #f)))
             (max-seq (%resolve-session-max-seq))
             (new-rt  (if tokp (open-model-session gguf max-seq tokp) (open-model-session gguf max-seq))))
        (unless new-rt (error "open-model-session failed" gguf))
        (set! (full-rt-worker-ctx-rt st) new-rt)
        (set! (full-rt-worker-ctx-active-slot st) slot)
        (set! (full-rt-worker-ctx-backend st) #f)
        (atomic-box-set! (.@ host active-slot-box) slot)
        (atomic-box-update! (.@ host swap-cnt-box) (lambda (cur) (+ cur 1)))))))

(def (%prog-unique-weight-dtypes prog)
  (let ((nw (:- (gpu-program-n-weights prog) :fixnum))
        (wd (gpu-program-weight-dtypes prog)))
    (if (or (fx<= nw 0) (not (vector? wd)))
      #f
      (let ((lim (fxmin nw (vector-length wd))))
        (let lp ((i 0) (acc '()))
          (if (fx>= i lim)
            (if (null? acc) #f acc)
            (let ((tt (vector-ref wd i)))
              (lp (fx+ i 1) (if (memv tt acc) acc (cons tt acc))))))))))

(def (%ensure-slot-backend-locked! (st : full-rt-worker-ctx) strat (use-span? : :boolean)
                                   (allow-sync-pack? : :boolean := #f))
  (or (full-rt-worker-ctx-backend st)
      (let* ((rt   (full-rt-worker-ctx-rt st))
             (prog (model-session-graph rt))
             (pp   (active-graph-pipeline-profile)))
        (if (.@ strat use-scheme-amx?)
          (.call pp .stage-all! prog #f (%prog-unique-weight-dtypes prog))
          (.call pp .stage-libraries! prog))
        (let* ((tenc (make-metal-tape-encoder prog))
               (c4   (create-c4-rewriter-stack))
               (avail (%live-avail-ram-mb))
               ;; Unpublished new backend has 0 active turns on it; heavy dense arena still
               ;; defers when `allow-sync-pack? = #f` while lightweight `Super32`/`HoloMoE` attach once.
               (_4d  (let-values (((swp prs) (%live-swap-pressure)))
                       (c4-rewriter-stack-attach-live-four-dim!
                         c4 prog tenc avail 8192 allow-sync-arena-pack?: allow-sync-pack? swap-used-mb: swp pressure-level: prs)
                       (rewriter-stack-upgrade-deferred-arena!
                         c4 prog tenc 0 avail 8192 allow-sync-pack?: allow-sync-pack? swap-used-mb: swp pressure-level: prs)))
               (pool (slot-natural-fork-ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)))
               (act  (make-metal-wave-actuator prog))
               (_prn (slot-natural-fork-enable-pruner-quiescent! act 0 avail 8192))
               (_pw  (slot-prewarm-zero-recompile-tapes! prog tenc c4 '(1 2 4 8) full-splitk?: allow-sync-pack? gdn-pool-opt: pool pruner-enabled?: _prn))
               (b    (make-actuator-decode-backend act (model-session-eos-ids rt) (model-session-mtp-draft-fn rt) #f
                       (lambda (na lslot . rest) (apply model-session-mtp-advance! rt na lslot rest)) #f #f use-span?)))
          (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
          (set! (full-rt-worker-ctx-actuator st) act)
          (set! (full-rt-worker-ctx-c4-stack st) c4)
          (set! (full-rt-worker-ctx-backend st) b)
          b))))

(def (%sync-stream-live-kv-locked! (st : full-rt-worker-ctx) (pos-before : :fixnum)
                                   (first-in-tok : :fixnum) emitted-rev)
  (let* ((rt        (full-rt-worker-ctx-rt st))
         (pos-after (if rt (:- (gpu-prog-pos (model-session-graph rt)) :fixnum) 0))
         (delta     (fx- pos-after pos-before))
         (fed-seq   (cons first-in-tok (reverse emitted-rev))))
    (if (and (fx>= delta 0) (fx<= delta (length fed-seq)))
      (let lp ((xs fed-seq) (k delta) (rev (full-rt-worker-ctx-live-kv-rev st)))
        (if (or (fx<= k 0) (null? xs))
          (begin
            (set! (full-rt-worker-ctx-live-kv-rev st) rev)
            (set! (full-rt-worker-ctx-live-kv-len st) pos-after))
          (lp (cdr xs) (fx- k 1) (cons (car xs) rev))))
      (when (not (fx= pos-after (full-rt-worker-ctx-live-kv-len st)))
        (set! (full-rt-worker-ctx-live-kv-rev st) '())
        (set! (full-rt-worker-ctx-live-kv-len st) 0)))))

;; Opcode 28 (`+op-idwr-full-warm+`): Serialized non-blocking slot pre-warm
;; (loads mmap + staged libraries + model-present AMX PSOs under worker FIFO gate).
(def (full-rt-worker-handle-warm! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] warm error: " (host-console-error-port))
      (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "warm-error-reply" (lambda ()
        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-warm+ seq 2 '(0)) 0 64 conn)
        (force-output conn))))
    (lambda ()
      (let* ((slot  (max 1 (%get-u32 req 4)))
             (entry (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin
            (host-port-write-subu8vector! (%enc-frame +op-idwr-full-warm+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (let ((prefetch-gguf #f))
            (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
              (let* ((t0       (%now-us))
                     (gguf     (list-ref (cdr entry) 1))
                     (strat    (resolve-decode-strategy "tree-spec"))
                     (was-warm? (and (full-rt-worker-ctx-rt st)
                                     (fx= (full-rt-worker-ctx-active-slot st) slot)
                                     (full-rt-worker-ctx-backend st))))
                (%ensure-slot-session-locked! host st slot gguf close-moe-fn)
                (%ensure-slot-backend-locked! st strat #f
                  (fx= (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) 0))
                (let-values (((swp prs) (%live-swap-pressure)))
                  (full-rt-worker-upgrade-arena-locked!
                    st (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) (%live-avail-ram-mb) 8192 swp prs))
                (unless was-warm?
                  (set! prefetch-gguf gguf))
                (let* ((rt  (full-rt-worker-ctx-rt st))
                       (vs  (model-session-vocab-size rt))
                       (dt  (max 1 (- (%now-us) t0)))
                       (rss (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
                  ;; Spawn generation-guarded off-lock MAP_SHARED MADV_WILLNEED PTE pre-wiring
                  ;; synchronously under gate so teardown always joins deterministically!
                  (when (string? prefetch-gguf)
                    (full-rt-worker-spawn-weight-wiring-locked!
                      st prefetch-gguf
                      (lambda () (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)))
                      %live-avail-ram-mb 8192 %live-swap-pressure))
                  (host-port-write-subu8vector!
                    (%enc-frame +op-idwr-full-warm+ seq 1 (list slot vs dt rss))
                    0 64 conn)
                  (force-output conn))))))))))

(def (full-rt-worker-handle-prefill! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] prefill error: " (host-console-error-port))
      (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "prefill-error-reply" (lambda ()
        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn)
        (force-output conn))))
    (lambda ()
      (let* ((slot (max 1 (%get-u32 req 4)))
             (plen (%get-u32 req 5))
             (pbuf (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
             (turns-str (if pbuf (utf8->string pbuf) ""))
             (entry (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin
            (host-console-displayln "[full-rt-worker] unknown slot=" slot (host-console-error-port))
            (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
            (let* ((t0 (%now-us))
                   (gguf (list-ref (cdr entry) 1)))
              (%ensure-slot-session-locked! host st slot gguf close-moe-fn)
              (%ensure-slot-backend-locked! st (resolve-decode-strategy "tree-spec") #f)
              (let-values (((ntoks _saved) (full-rt-worker-begin-chat-lcp-locked! st turns-str)))
                (let* ((rt  (full-rt-worker-ctx-rt st))
                       (vs  (model-session-vocab-size rt))
                       (dt  (max 1 (- (%now-us) t0)))
                       (rss (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
                  (if (<= ntoks 0)
                    (begin
                      (display "[full-rt-worker] begin-chat failed ntoks=" (host-console-error-port))
                      (display ntoks (host-console-error-port))
                      (newline (host-console-error-port))
                      (force-output (host-console-error-port))
                      (host-port-write-subu8vector! (%enc-frame +op-idwr-full-prefill+ seq 2 '(0)) 0 64 conn))
                    (host-port-write-subu8vector!
                      (%enc-frame +op-idwr-full-prefill+ seq 1 (list slot vs ntoks dt rss))
                      0 64 conn))
                  (force-output conn))))))))))

(def (full-rt-worker-handle-step! host st conn req seq)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] step error: " (host-console-error-port))
      (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "step-error-reply" (lambda ()
        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
        (force-output conn))))
    (lambda ()
      (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
        (full-rt-worker-drain-evict-locked! st)
        (let ((rt (full-rt-worker-ctx-rt st)))
          (if (or (not rt) (not (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget))))
            (begin
              (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
              (force-output conn))
            (let* ((temp (exact->inexact (/ (%get-u32 req 4) 1000.0)))
                   (seed (%get-u32 req 5))
                   (in-tok (:- (model-session-next-input-tok rt) :fixnum))
                   (out-u8 (make-u8vector 256 0))
                   (out-u4 (make-u32vector 4 0))
                   (plen (:- (residency-wave-guard-execute!
                               (lambda () (model-session-next-piece! rt temp seed out-u8 out-u4))
                               (lambda (_d) -99) #f 'primary-gen)
                             :fixnum))
                   (rss (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
              (if (< plen 0)
                (begin
                  (host-port-write-subu8vector! (%enc-frame +op-idwr-full-step+ seq 2 '(0)) 0 64 conn)
                  (force-output conn))
                (let ((hdr (%enc-frame +op-idwr-full-step+ seq 1
                             (list (u32vector-ref out-u4 0)
                                   (u32vector-ref out-u4 1)
                                   (u32vector-ref out-u4 2)
                                   (u32vector-ref out-u4 3)
                                   plen
                                   rss))))
                  (set! (full-rt-worker-ctx-live-kv-rev st)
                        (cons in-tok (full-rt-worker-ctx-live-kv-rev st)))
                  (set! (full-rt-worker-ctx-live-kv-len st)
                        (fx+ (full-rt-worker-ctx-live-kv-len st) 1))
                  (atomic-box-update! (.@ host step-cnt-box) (lambda (cur) (+ cur 1)))
                  (%write-frame+payload! conn hdr out-u8 plen)
                  (force-output conn))))))))))

;; Opcode 27 (`+op-idwr-full-stream+`): Zero-Bubble Persistent Single-TCP Burst Stream!
;; Supports `"span-first"` (`execute-span-turn-actor!` `'fast-abort` continuation kernel),
;; `"epistemic"` / `"forced-first"`, and modular `runtime/decode/` strategies with
;; zero-reset LCP KV+GDN multi-turn prefix reuse and adaptive residency circuit breaker!
(def (full-rt-worker-handle-stream! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] stream error: " (host-console-error-port))
      (display-exception e (host-console-error-port))
      (%full-rt-rpc-step! "stream-error-reply" (lambda ()
        (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 '(0)) 0 64 conn)
        (force-output conn))))
    (lambda ()
      (let* ((slot      (max 1 (%get-u32 req 4)))
             (tlen      (%get-u32 req 5))
             (req-max   (max 1 (min 65536 (%get-u32 req 6))))
             (temp      (exact->inexact (/ (%get-u32 req 7) 1000.0)))
             (seed      (max 1 (%get-u32 req 8)))
             (slen      (%get-u32 req 9))
             (th-wire   (%get-u32 req 10))
             (think-val (cond ((= th-wire 1) #t) ((= th-wire 2) #f) (else (current-enable-thinking?))))
             (tbuf      (if (> tlen 0) (%read-exact-bytes conn tlen) (make-u8vector 0)))
             (sbuf      (if (> slen 0) (%read-exact-bytes conn slen) (make-u8vector 0)))
             (turns-str (if tbuf (utf8->string tbuf) ""))
             (strat-nm  (if (and sbuf (> slen 0)) (utf8->string sbuf) "tree-spec"))
             (entry     (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin
            (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (let ((turn-rel? (make-atomic-fxbox 0)))
            (def (release-turn-once!)
              (if (fx= (atomic-fxbox-swap! turn-rel? 1 (memory-order acquire-release)) 0)
                (let-values (((_r nxt) (turn-release-once-next #f (:- (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) :fixnum))))
                  (atomic-fxbox-fetch-sub! %full-rt-active-turns 1 (memory-order acquire-release)) nxt)
                (:- (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) :fixnum)))
            (atomic-fxbox-fetch-add! %full-rt-active-turns 1 (memory-order acquire-release))
            (try
              (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
            (let* ((t0        (%now-us))
                   (gguf      (list-ref (cdr entry) 1))
                   (use-span? (or (string=? strat-nm "span-first") (string=? strat-nm "span")))
                   (strat     (with-catch (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (resolve-decode-strategy "tree-spec"))
                                          (lambda () (resolve-decode-strategy strat-nm)))))
              (%ensure-slot-session-locked! host st slot gguf close-moe-fn)
              (let ((bk (%ensure-slot-backend-locked! st strat use-span?)))
              (let ((c4-pre (full-rt-worker-ctx-c4-stack st))) (when (c4-rewriter-stack? c4-pre) (c4-rewriter-stack-on-turn-reset! c4-pre)))
              (let-values (((ntoks saved-toks) (parameterize ((current-enable-thinking? think-val)) (full-rt-worker-begin-chat-lcp-locked! st turns-str))))
                (let* ((rt   (full-rt-worker-ctx-rt st))
                       (prog (model-session-graph rt))
                       (_hs  (let ((c4-p (full-rt-worker-ctx-c4-stack st)))
                               (when (and (> ntoks 0) (c4-rewriter-stack? c4-p))
                                 (c4-rewriter-stack-sync-hologram-after-prefill! c4-p (make-metal-tape-encoder prog))
                                 (full-rt-worker-sync-spine-anchors-locked! st slot saved-toks ntoks turns-str think-val))))
                       (vs   (model-session-vocab-size rt))
                       (dt   (max 1 (- (%now-us) t0)))
                       (rss0 (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
                  (if (<= ntoks 0)
                    (begin
                      (display "[full-rt-worker] stream begin-chat failed ntoks=" (host-console-error-port))
                      (display ntoks (host-console-error-port))
                      (newline (host-console-error-port))
                      (force-output (host-console-error-port))
                      (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 '(0)) 0 64 conn)
                      (force-output conn))
                    (let* ((kv-rem       (fxmax 1 (fx- (:- (gpu-prog-max-seq prog) :fixnum)
                                                       (:- (gpu-prog-pos prog) :fixnum))))
                           (max-toks     (fxmax 1 (fxmin req-max kv-rem)))
                           (pos-before   (full-rt-worker-ctx-live-kv-len st))
                           (first-in-tok (:- (model-session-next-input-tok rt) :fixnum))
                           (emitted-rev  (make-atomic-box '()))
                           (out-u8   (make-u8vector 256 0))
                           (wave-buf (make-u8vector 24576 0))
                           (wave-pos (make-atomic-box 0))
                           (wave-rss (make-atomic-box rss0))
                           (step-box (make-atomic-box 0))
                           (broken?  (make-atomic-box #f))
                           (flush-wave!
                             (lambda ()
                               (let ((wlen (atomic-box-ref wave-pos)))
                                 (when (and (> wlen 0) (not (atomic-box-ref broken?)))
                                   (atomic-box-set! wave-pos 0)
                                   (with-catch
                                     (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t))
                                     (lambda ()
                                       (host-port-write-subu8vector! wave-buf 0 wlen conn)
                                       (force-output conn))))))))
                      ;; 1. Send initial prefill ACK frame on the single open TCP stream
                      (host-port-write-subu8vector!
                        (%enc-frame +op-idwr-full-stream+ seq 1 (list slot vs ntoks dt rss0))
                        0 64 conn)
                      (force-output conn)
                      ;; 2. Stream tokens via Span-First, Epistemic, or K=1 StreamingNaturalFork + modular decode engine
                      (let* ((append-frame!
                              (lambda (tok-id buf off len)
                                (unless (atomic-box-ref broken?)
                                  (let* ((st-i (atomic-box-ref step-box)) (need (+ 64 len))
                                         (hdr  (%enc-frame +op-idwr-full-stream+ seq +stream-status-token+ (list tok-id st-i len (atomic-box-ref wave-rss)))))
                                    (atomic-box-set! step-box (+ st-i 1))
                                    (atomic-box-update! (.@ host step-cnt-box) (lambda (cur) (+ cur 1)))
                                    (when (> (+ (atomic-box-ref wave-pos) need) 24576) (flush-wave!))
                                    (unless (atomic-box-ref broken?)
                                      (let ((wo (atomic-box-ref wave-pos)))
                                        (subu8vector-move! hdr 0 64 wave-buf wo)
                                        (when (> len 0) (subu8vector-move! buf off (+ off len) wave-buf (+ wo 64)))
                                        (atomic-box-set! wave-pos (+ wo need))))))))
                             (emit-text-str! (lambda (txt) (slot-natural-fork-emit-text! txt broken? (lambda (u8 off len) (append-frame! 0 u8 off len)) flush-wave!)))
                             (nf-box (make-atomic-box #f))
                             (tb-st  (slot-natural-fork-make-trigger-b-state prog turns-str max-toks temp think-val strat-nm))
                             (emit-token!
                              (lambda (tok-id)
                                (atomic-box-update! emitted-rev (lambda (cur) (cons tok-id cur)))
                                (unless (atomic-box-ref broken?)
                                  (let ((plen (model-session-decode-token->utf8! rt tok-id #f out-u8)))
                                    (when (> plen 0)
                                      (slot-natural-fork-observe-b1-token! tb-st tok-id (utf8->string (subu8vector out-u8 0 plen))))
                                    (append-frame! tok-id out-u8 0 plen)))))
                             (use-pb? (or (string=? strat-nm "epistemic") (string=? strat-nm "forced-first")))
                             (use-ecc? (slot-collapse-strategy? strat-nm))
                             (tel-summary
                              (cond
                                (use-ecc?
                                 (slot-collapse-run-stream!
                                   rt prog bk strat-nm first-in-tok max-toks temp seed emit-text-str! emit-token! flush-wave!))
                                (use-span?
                                 (let-values (((tsum sp-brk?)
                                               (full-rt-worker-run-span-first-stream!
                                                 st bk conn seq +op-idwr-full-stream+ +stream-status-token+
                                                 %enc-frame %write-frame+payload!
                                                 wave-buf out-u8 rss0 (.@ host step-cnt-box)
                                                 max-toks temp seed)))
                                   (when sp-brk? (atomic-box-set! broken? #t))
                                   tsum))
                                (use-pb?
                                 (let* ((prog  (model-session-graph rt))
                                        (tenc  (make-metal-tape-encoder prog))
                                        (guard (default-vsync-pre-wave-guard))
                                        (hooks (make-default-epistemic-hooks
                                                 2200000000 #f #f #f #f
                                                 (lambda (toks-s32 n run-lm)
                                                   (gpu-prog-sync-forced-span! prog tenc toks-s32 n run-lm))
                                                 #f
                                                 (vsync-pre-wave-guard-bank guard)))
                                        (ep-tel (epistemic-decode-run!
                                                 bk hooks
                                                 (model-session-next-input-tok rt)
                                                 (model-session-last-prompt-ids rt)
                                                 max-toks temp seed
                                                 (lambda (tk) (emit-token! tk) (flush-wave!)))))
                                   (vector
                                     (epistemic-decode-telemetry-tokens-emitted ep-tel)
                                     (fx+ (epistemic-decode-telemetry-l3-neural-waves ep-tel)
                                          (epistemic-decode-telemetry-lazy-kv-sync-waves ep-tel))
                                     (epistemic-decode-telemetry-tier0-forced-tokens ep-tel)
                                     (epistemic-decode-telemetry-l0-tlb-tokens ep-tel)
                                     (inexact->exact (round (* (epistemic-decode-telemetry-nsr ep-tel) 100.0)))
                                     (inexact->exact (round (epistemic-decode-telemetry-elapsed-ms ep-tel))))))
                                (else
                                 (let* ((tenc (make-metal-tape-encoder prog))
                                        (c4   (full-rt-worker-ctx-c4-stack st))
                                        (pool (slot-natural-fork-ensure-pool! (full-rt-worker-ctx-mimo-gdn-pool st)))
                                        (nf-a (slot-natural-fork-try-trigger-a!
                                                rt prog tenc turns-str first-in-tok max-toks temp think-val strat-nm pool c4 emit-text-str!)))
                                   (set! (full-rt-worker-ctx-mimo-gdn-pool st) pool)
                                   (if (vector? nf-a)
                                     (begin
                                       (atomic-box-set! nf-box nf-a)
                                       (unless (vector-ref nf-a 11) (emit-text-str! (vector-ref nf-a 0)))
                                       (slot-natural-fork-summary-vec nf-a 0 0 0.0 0 0 #f #f))
                                     (let* ((eng (make-decode-engine strat bk))
                                            (cb  (and (c4-rewriter-stack? c4)
                                                      (create-entropy-certificate-bridge
                                                        caller-floor: ArgmaxInvariantCert.
                                                        cs32-opt: (c4-rewriter-stack-active-certified-super32 c4)
                                                        holo-opt: (c4-rewriter-stack-active-holographic-moe-corouter c4)
                                                        tenc-opt: tenc)))
                                            (_tj (decode-engine-attach-trace-jit-bridge! eng (full-rt-worker-ensure-trace-jit-locked! st)))
                                            (_es (when (c4-rewriter-stack? c4) (decode-engine-attach-entropy-sensor! eng (c4-rewriter-stack-active-logit-entropy-sensor c4))))
                                            (_cb (when cb (entropy-certificate-bridge-reset! cb) (decode-engine-attach-cert-bridge! eng cb)))
                                            (tel (decode-engine-run! eng first-in-tok (model-session-last-prompt-ids rt)
                                                                     max-toks temp seed emit-token! flush-wave! #f
                                                                     (lambda () (slot-natural-fork-trigger-b-ready? tb-st))))
                                            (em0 (decode-telemetry-tokens-emitted tel))
                                            (nf-b (and (slot-natural-fork-trigger-b-ready? tb-st)
                                                       (slot-natural-fork-exec-trigger-b! rt prog tenc tb-st (max 0 (- max-toks em0)) pool c4 emit-text-str!))))
                                       (if (vector? nf-b)
                                         (begin
                                           (atomic-box-set! nf-box nf-b)
                                           (unless (vector-ref nf-b 11) (emit-text-str! (string-append "\n\n" (vector-ref nf-b 0))))
                                           (slot-natural-fork-summary-vec
                                             nf-b em0 (decode-telemetry-waves tel) (decode-telemetry-elapsed-ms tel)
                                             (decode-telemetry-draft-proposed tel) (decode-telemetry-draft-accepted tel)
                                             (decode-engine-entropy-governor eng) cb))
                                         (vector em0 (decode-telemetry-waves tel) (decode-telemetry-draft-proposed tel) (decode-telemetry-draft-accepted tel)
                                                 (inexact->exact (round (* (decode-telemetry-avg-accept-len tel) 100.0)))
                                                 (inexact->exact (round (decode-telemetry-elapsed-ms tel)))
                                                 (decode-engine-entropy-governor eng) cb))))))))
                             ;; 3. Sync live KV/GDN ledger for multi-turn LCP reuse & flush trailing UTF-8
                             (_kv-sync (unless (or use-span? use-ecc?)
                                         (%sync-stream-live-kv-locked! st pos-before first-in-tok (atomic-box-ref emitted-rev))))
                             (eos-len (if (atomic-box-ref broken?) 0
                                          (model-session-decode-token->utf8! rt 0 #t out-u8)))
                             (rss-end (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
                        (full-rt-worker-drain-evict-locked! st)
                        (flush-wave!)
                        (unless (atomic-box-ref broken?)
                          (when (> eos-len 0)
                            (with-catch
                              (lambda (_e) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t) (void))
                              (lambda ()
                                (%write-frame+payload! conn
                                  (%enc-frame +op-idwr-full-stream+ seq +stream-status-token+
                                    (list 0 (atomic-box-ref step-box) eos-len rss-end))
                                  out-u8 eos-len))))
                          (let* ((emitted-n (vector-ref tel-summary 0))
                                 (em-rev    (atomic-box-ref emitted-rev))
                                 (eos-hit?  (and (pair? em-rev)
                                                 (memv (car em-rev) (model-session-eos-ids rt))))
                                 (fr-code   (if (and (not eos-hit?) (fx>= emitted-n max-toks)) 1 0))
                                 (egov-opt  (and (fx>= (vector-length tel-summary) 7) (vector-ref tel-summary 6)))
                                 (cb-opt    (and (fx>= (vector-length tel-summary) 8) (vector-ref tel-summary 7)))
                                 (meta-u8   (let-values (((adv tot cur res) (full-rt-worker-wiring-stats st))
                                                         ((swp prs) (%live-swap-pressure)))
                                              (worker-collect-acceleration-json (full-rt-worker-ctx-c4-stack st) (full-rt-worker-ctx-trace-jit st) egov-opt adv tot cur res cb-opt swp prs (make-metal-tape-encoder prog) (atomic-box-ref nf-box) (full-rt-worker-ctx-spine-slab-ledger st))))
                                 (meta-len  (u8vector-length meta-u8)))
                            (%full-rt-rpc-step! "stream-done-reply" (lambda ()
                              (%write-frame+payload! conn
                                (%enc-frame +op-idwr-full-stream+ seq +stream-status-done+
                                  (list emitted-n (vector-ref tel-summary 1) (vector-ref tel-summary 2)
                                        (vector-ref tel-summary 3) (vector-ref tel-summary 4)
                                        (vector-ref tel-summary 5) rss-end 0 fr-code meta-len))
                                meta-u8 meta-len)
                              (force-output conn)))
                            (when (fx= (release-turn-once!) 0)
                              (let-values (((swp prs) (%live-swap-pressure)))
                                (full-rt-worker-upgrade-arena-locked! st 0 (%live-avail-ram-mb) 8192 swp prs))
                              (full-rt-worker-resume-weight-wiring-locked! st (lambda () (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire))) %live-avail-ram-mb 8192 %live-swap-pressure))))))))))))
              (finally (release-turn-once!)))))))))

(def (%client-next-seq! client) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (.@ client seq-box) 1 (memory-order relaxed)) 1))

;; Coordinator-side RPC clients (0 MB GPU in Coordinator!)
(def (remote-moe-full-prefill! client slot turns-str)
  (let* ((seq (%client-next-seq! client))
         (pbytes (string->utf8 turns-str))
         (plen (u8vector-length pbytes))
         (hdr (%enc-frame +op-idwr-full-prefill+ seq 0 (list slot plen)))
         (conn (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                      port-number: (.@ client tcp-port)
                                      coalesce: #f))))
    (try
      (%write-frame+payload! conn hdr pbytes plen)
      (force-output conn)
      (let ((rep (%read-exact-bytes conn 64)))
        (unless (and rep (= (%get-u32 rep 0) +full-rpc-magic+)
                     (= (%get-u32 rep 1) +op-idwr-full-prefill+)
                     (= (%get-u32 rep 2) seq) (= (%get-u32 rep 3) 1))
          (error "remote-moe-full-prefill!: worker prefill failed" slot))
        `((active-slot   . ,(%get-u32 rep 4))
          (vocab-size    . ,(%get-u32 rep 5))
          (prompt-tokens . ,(%get-u32 rep 6))
          (prefill-ms    . ,(/ (%get-u32 rep 7) 1000.0))
          (rss-mb        . ,(%get-u32 rep 8))))
      (finally (%full-rt-rpc-step! "prefill-client-close" (lambda () (host-port-close! conn)))))))

(def (remote-moe-full-step! client (temperature 0.0) (seed 42))
  (let* ((seq (%client-next-seq! client))
         (tm (inexact->exact (round (* (max 0.0 temperature) 1000.0))))
         (hdr (%enc-frame +op-idwr-full-step+ seq 0 (list tm (max 1 seed))))
         (conn (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                      port-number: (.@ client tcp-port)
                                      coalesce: #f))))
    (try
      (host-port-write-subu8vector! hdr 0 64 conn)
      (force-output conn)
      (let ((rep (%read-exact-bytes conn 64)))
        (unless (and rep (= (%get-u32 rep 0) +full-rpc-magic+)
                     (= (%get-u32 rep 1) +op-idwr-full-step+)
                     (= (%get-u32 rep 2) seq) (= (%get-u32 rep 3) 1))
          (error "remote-moe-full-step!: worker step failed"))
        (let* ((plen (%get-u32 rep 8))
               (pbuf (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
               (piece (if pbuf (utf8->string pbuf) "")))
          `((tok-id  . ,(%get-u32 rep 4))
            (is-eos  . ,(= 1 (%get-u32 rep 5)))
            (nan-inf . ,(%get-u32 rep 6))
            (step-ms . ,(/ (%get-u32 rep 7) 1000.0))
            (rss-mb  . ,(%get-u32 rep 9))
            (piece   . ,piece))))
      (finally (%full-rt-rpc-step! "step-client-close" (lambda () (host-port-close! conn)))))))

;; Barrier-free persistent single-TCP stream cursor (`rpcReconnects == 0`) so
;; callers inside `:std/control` delimited continuations can safely capture!
;; Handle layout: #(conn seq vs nprompt emitted last-rss closed?)
(def (open-remote-moe-full-stream! client slot turns-str max-tokens
                                   (temperature 0.0) (seed 42)
                                   (strategy-name "tree-spec")
                                   (enable-thinking? 'inherit))
  (let* ((seq (%client-next-seq! client))
         (tbytes (string->utf8 turns-str))
         (tlen   (u8vector-length tbytes))
         (sbytes (string->utf8 (if (string? strategy-name) strategy-name "tree-spec")))
         (slen   (u8vector-length sbytes))
         (tm     (inexact->exact (round (* (max 0.0 temperature) 1000.0))))
         (th-w   (cond ((eq? enable-thinking? #t) 1) ((eq? enable-thinking? #f) 2) (else 0)))
         (hdr    (%enc-frame +op-idwr-full-stream+ seq 0
                   (list slot tlen (max 1 max-tokens) tm (max 1 seed) slen th-w)))
         (conn   (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                        port-number: (.@ client tcp-port)
                                        coalesce: #f))))
    (let ((pkt (make-u8vector (+ 64 tlen slen) 0)))
      (subu8vector-move! hdr 0 64 pkt 0)
      (when (> tlen 0) (subu8vector-move! tbytes 0 tlen pkt 64))
      (when (> slen 0) (subu8vector-move! sbytes 0 slen pkt (+ 64 tlen)))
      (host-port-write-subu8vector! pkt 0 (+ 64 tlen slen) conn)
      (force-output conn))
    (let ((ack (%read-exact-bytes conn 64)))
      (unless (and ack (= (%get-u32 ack 0) +full-rpc-magic+)
                   (= (%get-u32 ack 1) +op-idwr-full-stream+)
                   (= (%get-u32 ack 2) seq) (= (%get-u32 ack 3) 1))
        (%full-rt-rpc-step! "stream-open-fail-close" (lambda () (host-port-close! conn)))
        (error "open-remote-moe-full-stream!: worker prefill/stream open failed" slot))
      (vector conn seq (%get-u32 ack 5) (%get-u32 ack 6) 0 (%get-u32 ack 8) #f))))

(def (remote-moe-full-stream-close! h)
  (when (and (vector? h) (not (vector-ref h 6)))
    (vector-set! h 6 #t)
    (%full-rt-rpc-step! "stream-client-close" (lambda () (host-port-close! (vector-ref h 0))))))

;; Reads next event from the persistent TCP stream without dynamic-wind barriers:
;;   - returns `(list 'token step tid piece)`
;;   - or `(cons 'done summary-alist)` (and closes the TCP socket)
(def (remote-moe-full-stream-next! h)
  (let* ((conn    (vector-ref h 0))
         (vs      (vector-ref h 2))
         (nprompt (vector-ref h 3))
         (emitted (vector-ref h 4))
         (last-rss (vector-ref h 5))
         (frm     (%read-exact-bytes conn 64)))
    (if (or (not frm) (not (= (%get-u32 frm 0) +full-rpc-magic+)))
      (begin
        (remote-moe-full-stream-close! h)
        (cons 'done
              `((vocab-size            . ,vs)
                (prompt-tokens-encoded . ,nprompt)
                (tokens-generated      . ,emitted)
                (end-rss-mb            . ,last-rss)
                (total-nan-inf         . 0))))
      (let ((st (%get-u32 frm 3)))
        (cond
         ((= st +stream-status-token+)
          (let* ((tid   (%get-u32 frm 4))
                 (step  (%get-u32 frm 5))
                 (plen  (%get-u32 frm 6))
                 (rss   (%get-u32 frm 7))
                 (pbuf  (if (> plen 0) (%read-exact-bytes conn plen) (make-u8vector 0)))
                 (piece (if pbuf (utf8->string pbuf) "")))
            (vector-set! h 4 (+ emitted 1))
            (vector-set! h 5 rss)
            (list 'token step tid piece)))
         ((= st +stream-status-done+)
          (let* ((mlen  (%get-u32 frm 13))
                 (mbuf  (if (and (fx> mlen 0) (fx<= mlen 4096)) (%read-exact-bytes conn mlen) #f))
                 (accel (and mbuf (worker-decode-acceleration-json mbuf))))
            (remote-moe-full-stream-close! h)
            (cons 'done
                  `((vocab-size            . ,vs)
                    (prompt-tokens-encoded . ,nprompt)
                    (tokens-generated      . ,(%get-u32 frm 4))
                    (waves                 . ,(%get-u32 frm 5))
                    (draft-proposed        . ,(%get-u32 frm 6))
                    (draft-accepted        . ,(%get-u32 frm 7))
                    (avg-tau               . ,(/ (%get-u32 frm 8) 100.0))
                    (elapsed-ms            . ,(%get-u32 frm 9))
                    (end-rss-mb            . ,(%get-u32 frm 10))
                    (total-nan-inf         . ,(%get-u32 frm 11))
                    (finish-reason         . ,(if (= (%get-u32 frm 12) 1) 'length 'stop))
                    (acceleration          . ,accel)))))
         (else
          (remote-moe-full-stream-close! h)
          (error "remote-moe-full-stream-next!: worker stream error status" st)))))))

(def (remote-moe-full-warm! client slot)
  (let* ((seq  (%client-next-seq! client))
         (req  (%enc-frame +op-idwr-full-warm+ seq 0 (list slot)))
         (conn (host-transport-open-tcp-client
                 (list server-address: (.@ client host-addr)
                       port-number:    (.@ client tcp-port)
                       coalesce:       #f))))
    (try
      (host-port-write-subu8vector! req 0 64 conn)
      (force-output conn)
      (let ((rep (%read-exact-bytes conn 64)))
        (unless (and rep (= (%get-u32 rep 0) +full-rpc-magic+) (= (%get-u32 rep 3) 1))
          (error "remote-moe-full-warm!: worker error" slot))
        `((active-slot . ,(%get-u32 rep 4))
          (vocab-size  . ,(%get-u32 rep 5))
          (warm-ms     . ,(/ (%get-u32 rep 6) 1000.0))
          (rss-mb      . ,(%get-u32 rep 7))))
      (finally (%full-rt-rpc-step! "warm-client-close" (lambda () (host-port-close! conn)))))))

;; Convenience wrapper for non-continuation callers.
(def (remote-moe-full-stream! client slot turns-str max-tokens
                              (temperature 0.0) (seed 42)
                              (strategy-name "tree-spec")
                              (on-piece-fn #f)
                              (enable-thinking? 'inherit))
  (let ((h (open-remote-moe-full-stream! client slot turns-str max-tokens temperature seed strategy-name enable-thinking?)))
    (let lp ()
      (let ((ev (remote-moe-full-stream-next! h)))
        (if (eq? (car ev) 'token)
          (begin
            (when on-piece-fn (on-piece-fn (cadr ev) (caddr ev) (cadddr ev)))
            (lp))
          (cdr ev))))))
