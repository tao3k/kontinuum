;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executing ModelSpec Graph IR + Batched 4-Branch SRFI-226 Tree-Race E2E Verification
;;; (`benchmarks/spec-exec-and-tree-race-verify.ss`):
;;;   - Executing ModelSpec + FP16 MPS: Executing `ModelSpec` Graph IR across GQA/QK-Norm/MLA+MoE +
;;;     Real `Qwen2.5-3B-Instruct` FP16 Safetensors bare-`MTLBuffer`
;;;     `metal-mps-ext-v1` vs `Audit0ULP` speedup & top-1 parity.
;;;   - Batched 4-Branch SRFI-226 Tree-Race: 4-Branch Shared-Prefix Batched GPU Wave (`B=4`, `prefills=1`)
;;;     SRFI-226 + C11 Byte-DFA + zero-KV-copy COW Tree-Repair (zero sibling stall on
;;;     per-branch rollback, SRFI-230 atomic CAS unique winner + O(1) loser slab
;;;     prune) verified BOTH locally AND over `:std/ensemble/network`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/actor
        :std/io
        :std/net/address
        :std/os/device
        :std/os/fcntl
        :std/os/pipe
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :std/ensemble/network
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/fact-store
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/plan-repair
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %tree-passphrase (string->utf8 "kontinuum-spec-tree-race-pass"))
(def %tree-dfa-regex "\\{\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")
(def %tree-prompt "Output exact JSON {\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (make-tree-server-state mdir linear-mode linear-0ulp?)
  (let* ((tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (model (c-kont-model-load mdir "auto" "q4_0" 16))
         (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (emmu-arena-create 256 kv-bytes))
         (engine (c-kont-engine-create "auto" model arena 64 512))
         (bctx (c-kont-batch-ctx-create model 64 512))
         (bctx-pf (c-kont-batch-ctx-create model 64 512))
         (radix (radix-create arena 64))
         (wake-pair (if (fx= (c-kont-engine-supports-async-pipeline engine) 1)
                      (let-values (((idev ofd) (pipe 'in)))
                        (fcntl-setfl! ofd O_NONBLOCK)
                        (c-kont-engine-set-wake-fd engine ofd)
                        (cons idev ofd))
                      (cons #f -1)))
         (st (make-server-state
               "Qwen2.5-3B-Instruct" model tok digit-tbl arena engine bctx bctx-pf radix
               8 512 256 kv-bytes 16 64
               (make-hash-table) (make-hash-table)
               (create-fact-store)
               (create-graph-kv-store)
               #f
               (make-completion-fifo-gate 'kont-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               linear-mode
               (if linear-0ulp? "metal-0ulp-native" "metal-mps-ext-v1")
               linear-0ulp?
               (if linear-0ulp? 1 0)
               '() '() (make-atomic-fxbox 0)
               (car wake-pair) (cdr wake-pair) #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (start-fanout-post-worker! st)
    st))

(def (run-worker-proc node-id ks-dir ucan-db mdir)
  (let* ((ks (open-persistent-keystore ks-dir %tree-passphrase))
         (did (car (Keystore-list-keys ks)))
         (cap (open-capability-context ucan-db ks))
         (ehost (open-ensemble-actor-host did cap))
         (ahost (ensemble-host-actor-host ehost))
         (peer-done (make-completion 'p18-peer-done))
         (_ (ensemble-host-set-disconnect-hook! ehost
              (lambda (_peer-did) (completion-try-post! peer-done #t))))
         (addr (ensemble-host-listen! ehost (InetAddress localhost4 0)))
         (st (make-tree-server-state mdir "audit" #t))
         (_sched (spawn/name 'p18-worker-sched (lambda () (scheduler-loop! st))))
         (peer (start-engine-actor! st actor-host: ahost actor-name: "kontinuum-engine")))
    (displayln "READY " node-id " " did " " (address->string addr))
    (force-output)
    (thread-join! (LocalActor-thread peer))
    (completion-wait! peer-done)
    (ensemble-host-close! ehost)
    (CapabilityContext-close cap)
    (Closer-close ks)
    (exit 0)))

(def (run-coordinator exe-path mdir)
  ;; 1. Executing ModelSpec + FP16 MPS: Spec-driven Metal multi-arch 0-ULP + Real Qwen2.5-0.5B FP16 MPS!
  (unless (and (fx= (c-kont-model-spec-self-test) 1)
               (fx= (c-kont-verify-qwen3-qk-norm-parity "metal") 1)
               (fx= (c-kont-verify-mla-moe-0ulp "metal") 1))
    (error "Executing ModelSpec + FP16 MPS ModelSpec-driven Metal multi-arch 0-ULP verification failed"))
  (let* ((m-f16 (c-kont-model-load mdir "auto" "f16" 16))
         (fp16-out (make-f64vector 4 0.0))
         (fp16-ok (c-kont-linear-mps-bench-real-model-f64 m-f16 128 3 fp16-out))
         (fp16-mps-ms (f64vector-ref fp16-out 0))
         (fp16-aud-ms (f64vector-ref fp16-out 1))
         (fp16-diff   (f64vector-ref fp16-out 2))
         (fp16-ext-n  (inexact->exact (round (f64vector-ref fp16-out 3))))
         (fp16-spd    (if (> fp16-mps-ms 0.0) (/ fp16-aud-ms fp16-mps-ms) 0.0)))
    (c-kont-model-destroy m-f16)
    (unless (and (fx= fp16-ok 1) (> fp16-ext-n 0) (> fp16-spd 1.0) (< fp16-diff 0.5))
      (error "Executing ModelSpec + FP16 MPS real Qwen2.5-0.5B FP16 MPS benchmark failed"
             fp16-ok fp16-mps-ms fp16-aud-ms fp16-diff fp16-ext-n))

    ;; 2. Local 4-Branch Tree Collect-All: Local 4-Branch Shared-Prefix Batched SRFI-226 Tree Collect-All.
    (let* ((branch-specs
            '(("b0-policy-repair"  #f       "delete" #f)
              ("b1-clean-sibling"  "delete" #f       #f)
              ("b2-live-retract"   "delete" "create" #t)
              ("b3-double-guard"   #f       "delete" #t)))
           (local-st (make-tree-server-state mdir "audit" #t))
           (_lsched (spawn/name 'p18-local-sched (lambda () (scheduler-loop! local-st))))
           (lpeer (start-engine-actor! local-st actor-name: "kontinuum-local"))
           (coll-res
            (engine-actor-call lpeer
              ['tree-repair-race "tree-local-collect" %tree-prompt 32 %tree-dfa-regex
                "action\":\"" 6 branch-specs 'collect-all-valid 4]
              timeout: 30.0))
           (c-brs (alist-get coll-res 'branches '()))
           (b1 (list-ref c-brs 1)))
      (unless (and (fx= (alist-get coll-res 'prompt-prefills 0) 1)
                   (fx= (alist-get coll-res 'reprefilled-prompt-tokens -1) 0)
                   (fx= (alist-get coll-res 'client-resubmits -1) 0)
                   (fx= (alist-get coll-res 'max-wave-batch 0) 4)
                   (fx>= (alist-get coll-res 'total-repairs 0) 3)
                   (fx>= (alist-get coll-res 'total-continuation-aborts 0) 3)
                   (fx= (alist-get b1 'repairs-used -1) 0)
                   (fx= (alist-get coll-res 'cow-slabs-before -1) 0)
                   (fx= (alist-get coll-res 'cow-slabs-after -1) 0)
                   (let chk ((xs c-brs))
                     (or (null? xs)
                         (and (eq? (alist-get (car xs) 'status) 'accepted)
                              (eq? (alist-get (car xs) 'dfa-valid-utf8) #t)
                              (chk (cdr xs))))))
        (error "Batched 4-Branch SRFI-226 Tree-Race local collect-all tree repair failed" coll-res))
      (engine-actor-call lpeer 'stop timeout: 5.0)
      (request-server-shutdown! local-st)
      (reset-server-shutdown!)

      ;; 3. Remote 4-Branch CAS Tree-Race: Remote Multi-Process `:std/ensemble/network` 4-Branch CAS Winner-Take-All Race!
      (let* ((tmp-dir (string-append "/tmp/kont-spec-tree-"
                                     (number->string (inexact->exact (floor (now-ms))))))
             (_ (create-directory* tmp-dir))
             (root-ks (make-memory-keystore %tree-passphrase))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire (+ (current-time-seconds) 3600))
             (mk-cred
              (lambda (name)
                (let* ((ks-dir (string-append tmp-dir "/" name ".ks"))
                       (db-path (string-append tmp-dir "/" name ".ucan.sqlite"))
                       (ks (create-persistent-keystore ks-dir %tree-passphrase))
                       (did (Keystore-generate-key! ks))
                       (cap (open-capability-context db-path ks)))
                  (CapabilityContext-add-root! cap root-did)
                  (CapabilityContext-add-output-anchor!
                    cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
                  (CapabilityContext-close cap)
                  (Closer-close ks)
                  (values ks-dir db-path did)))))
        (let-values (((w-ks w-db _w-did0) (mk-cred "worker-p18"))
                     ((c-ks c-db _c-did0) (mk-cred "coord-p18")))
          (let* ((wp (open-process
                       (list path: exe-path
                             arguments: (list "-:p4,max-heap=1G" "worker" "worker-p18" w-ks w-db mdir)
                             stdin-redirection: #f
                             stdout-redirection: #t
                             stderr-redirection: #f)))
                 (line (read-line wp)))
            (unless (and (string? line) (fx>= (string-length line) 6)
                         (equal? (substring line 0 6) "READY "))
              (error "Remote SpecExec & Tree-Race worker failed to start" line))
            (let* ((parts (string-split line #\space))
                   (w-did (list-ref parts 2))
                   (w-addr (string->address (list-ref parts 3)))
                   (cks (open-persistent-keystore c-ks %tree-passphrase))
                   (cdid (car (Keystore-list-keys cks)))
                   (ccap (open-capability-context c-db cks))
                   (ehost (open-ensemble-actor-host cdid ccap))
                   (ahost (ensemble-host-actor-host ehost))
                   (router (start-cluster-router! ensemble-host: ehost))
                   (_conn (ensemble-host-connect! ehost w-did (list w-addr)))
                   (w-handle (Handle w-did "kontinuum-engine")))
              (cluster-call router ['register-worker "worker-p18" w-did w-handle "audit" #t])
              (let* ((race-res
                      (cluster-call router
                        ['tree-repair-race "tree-remote-race" %tree-prompt 32 %tree-dfa-regex
                          "action\":\"" 6 branch-specs 'race-first-valid 4 #t]
                        timeout: 30.0))
                     (win-idx (alist-get race-res 'winner-idx -1))
                     (pruned  (alist-get race-res 'losers-pruned -1))
                     (r-brs   (alist-get race-res 'branches '()))
                     (win-br  (and (fx>= win-idx 0) (list-ref r-brs win-idx)))
                     (rstats  (parameterize ((current-actor-host ahost))
                                (engine-actor-call w-handle ['stats] timeout: 10.0)))
                     (rlive   (alist-get rstats 'live-cow-slabs -1)))
                (unless (and (fx= (alist-get race-res 'prompt-prefills 0) 1)
                             (fx= (alist-get race-res 'reprefilled-prompt-tokens -1) 0)
                             (fx= (alist-get race-res 'max-wave-batch 0) 4)
                             (fx>= win-idx 0)
                             (fx= pruned 3)
                             win-br
                             (eq? (alist-get win-br 'status) 'accepted)
                             (eq? (alist-get win-br 'dfa-valid-utf8) #t)
                             (fx= (alist-get race-res 'cow-slabs-after -1) 0)
                             (fx= rlive 0))
                  (error "Batched 4-Branch SRFI-226 Tree-Race remote CAS tree race failed" race-res rstats))
                (parameterize ((current-actor-host ahost))
                  (engine-actor-call w-handle 'stop timeout: 5.0))
                (cluster-call router 'stop timeout: 5.0)
                (ensemble-host-close! ehost)
                (CapabilityContext-close ccap)
                (Closer-close cks)
                (process-status wp)
                (displayln
                  "SPEC_EXEC_AND_TREE_RACE_E2E_OK"
                  " | fp16_b128_mps_ms=" (/ (round (* fp16-mps-ms 100.0)) 100.0)
                  " | fp16_b128_aud_ms=" (/ (round (* fp16-aud-ms 100.0)) 100.0)
                  " | fp16_speedup=" (/ (round (* fp16-spd 100.0)) 100.0) "x"
                  " | fp16_ext_dispatches=" fp16-ext-n
                  " | collect_branches=" (length c-brs)
                  " | collect_max_B=" (alist-get coll-res 'max-wave-batch)
                  " | collect_repairs=" (alist-get coll-res 'total-repairs)
                  " | sibling_b1_repairs=" (alist-get b1 'repairs-used)
                  " | remote_race_winner=" win-idx
                  " | remote_losers_pruned=" pruned
                  " | prefills=1"
                  " | reprefill_toks=0"
                  " | live_cow_slabs=" rlive
                  " | winner_json=" (alist-get win-br 'full-text)
                  " | b0_json=" (alist-get (list-ref c-brs 0) 'full-text)
                  " | b2_json=" (alist-get (list-ref c-brs 2) 'full-text))
                (exit 0)))))))))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "worker"))
    (run-worker-proc (list-ref args 1) (list-ref args 2) (list-ref args 3) (list-ref args 4)))
   (else
    (let ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
          (exe  (or (and (pair? (command-line)) (car (command-line)))
                    ".gerbil/bin/kontinuum-spec-tree-race-verify")))
      (run-coordinator exe mdir)))))
