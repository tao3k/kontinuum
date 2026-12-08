;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ModelSpec Graph IR + SRFI-226 Byte-DFA COW Repair Live E2E Verification
;;; (`benchmarks/model-spec-and-continuation-repair-verify.ss`):
;;;   - Direction A: Declarative `ModelSpec` Graph IR (4 topologies + rename
;;;     invariance + live `Qwen2.5-3B-Instruct`) & real bare-`MTLBuffer`
;;;     external `MPSMatrixMultiplication` provider (`kappa` speedup + Audit0ULP
;;;     zero-external-dispatch isolation).
;;;   - Direction B: Live SRFI-226 delimited continuation + C11 Byte-DFA +
;;;     zero-KV-copy COW KV branch semantic repair (`0` prompt re-prefill, `0` client
;;;     resubmits, exact Byte-DFA state restoration, `0` leaked COW slabs)
;;;     verified BOTH locally (`LocalActor`) AND across separate OS processes
;;;     over `:std/ensemble/network` (Mutual TLS + Ed25519 DID + UCAN).

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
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
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %ms-rep-passphrase (string->utf8 "kontinuum-model-spec-repair-pass"))
(def %ms-rep-dfa-regex "\\{\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")
(def %ms-rep-prompt "Output exact JSON {\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (make-repair-server-state mdir linear-mode linear-0ulp?)
  (let* ((tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (model (c-kont-model-load mdir "auto" "q4_0" 16))
         (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 256 kv-bytes))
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
               (make-live-fact-store)
               (create-graph-kv-store)
               #f
               (make-mutex 'kont-q) (make-condition-variable 'kont-q) '()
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
    (start-smp-post-worker! st)
    st))

(def (run-worker-proc node-id ks-dir ucan-db mdir)
  (let* ((ks (open-persistent-keystore ks-dir %ms-rep-passphrase))
         (did (car (Keystore-list-keys ks)))
         (cap (open-capability-context ucan-db ks))
         (ehost (open-ensemble-actor-host did cap))
         (ahost (ensemble-host-actor-host ehost))
         (peer-done (make-completion 'p17-peer-done))
         (_ (ensemble-host-set-disconnect-hook! ehost
              (lambda (_peer-did) (completion-try-post! peer-done #t))))
         (addr (ensemble-host-listen! ehost (InetAddress localhost4 0)))
         (st (make-repair-server-state mdir "audit" #t))
         (_sched (spawn/name 'p17-worker-sched (lambda () (scheduler-loop! st))))
         (peer (start-engine-actor! st actor-host: ahost actor-name: "kontinuum-engine")))
    (displayln "READY " node-id " " did " " (address->string addr))
    (force-output)
    (thread-join! (LocalActor-thread peer))
    (completion-wait! peer-done)
    (ensemble-host-close! ehost)
    (CapabilityContext-close cap)
    (Closer-close ks)
    (exit 0)))

(def (verify-repair-result! label res)
  (let ((acc (alist-get res 'accepted #f))
        (rep (alist-get res 'repairs-used 0))
        (abr (alist-get res 'continuation-aborts 0))
        (rpf (alist-get res 'reprefilled-prompt-tokens -1))
        (crs (alist-get res 'client-resubmits -1))
        (pp  (alist-get res 'verified-prefix-preserved #f))
        (dr  (alist-get res 'dfa-state-restored-exact #f))
        (dv  (alist-get res 'dfa-valid-utf8 #f))
        (sb  (alist-get res 'cow-slabs-before -1))
        (sa  (alist-get res 'cow-slabs-after -1))
        (txt (alist-get res 'full-text "")))
    (unless (and acc (fx>= rep 1) (fx>= abr 1)
                 (fx= rpf 0) (fx= crs 0) pp dr dv
                 (fx= sb 0) (fx= sa 0))
      (error "SRFI-226 Byte-DFA COW Repair repair invariant failed" label res))
    (when (and (string? txt)
               (let ((n (string-length txt)) (m 6))
                 (let lp ((i 0))
                   (cond ((fx> (fx+ i m) n) #f)
                         ((equal? (substring txt i (fx+ i m)) "delete") #t)
                         (else (lp (fx+ i 1)))))))
      (error "SRFI-226 Byte-DFA COW Repair forbidden substring survived repair!" label txt))
    res))

(def (run-coordinator exe-path mdir)
  ;; 1. Direction A: Declarative ModelSpec Graph IR + Real Bare-Pointer MPS Provider.
  (unless (fx= (c-kont-model-spec-self-test) 1)
    (error "Direction A failed: kont_model_spec_self_test != 1"))
  (unless (fx= (c-kont-linear-backend-self-test) 1)
    (error "Direction A failed: kont_linear_backend_self_test != 1"))
  (let* ((bench-out (make-f64vector 3 0.0))
         (mps-ok (c-kont-linear-mps-verify-and-bench-f64 128 1024 2048 10 bench-out))
         (mps-ms (f64vector-ref bench-out 0))
         (aud-ms (f64vector-ref bench-out 1))
         (max-df (f64vector-ref bench-out 2))
         (speedup (if (> mps-ms 0.0) (/ aud-ms mps-ms) 0.0)))
    (unless (and (fx= mps-ok 1) (> speedup 1.0) (< max-df 0.05))
      (error "Direction A MPS bare-pointer bench failed" mps-ok mps-ms aud-ms max-df))

    ;; 2. Direction B1: Local Live SRFI-226 + Byte-DFA + zero-KV-copy COW KV Repair.
    (let* ((local-st (make-repair-server-state mdir "audit" #t))
           (qwen-summary (c-kont-model-spec-model-summary (server-state-model local-st)))
           (qwen-ops (c-kont-model-spec-layer-op-count (server-state-model local-st)))
           (qwen-dig (c-kont-model-spec-model-digest (server-state-model local-st)))
           (_lsched (spawn/name 'p17-local-sched (lambda () (scheduler-loop! local-st))))
           (lpeer (start-engine-actor! local-st actor-name: "kontinuum-local"))
           (local-res
            (verify-repair-result! 'local-policy
              (engine-actor-call lpeer
                ['generate-repairable "repair-local-1" %ms-rep-prompt 32 %ms-rep-dfa-regex
                  "action\":\"" 6 "delete" #f 4]
                timeout: 30.0)))
           (retract-res
            (verify-repair-result! 'local-retract
              (engine-actor-call lpeer
                ['generate-repairable "repair-local-2" %ms-rep-prompt 32 %ms-rep-dfa-regex
                  "action\":\"" 6 "delete" #t 4]
                timeout: 30.0))))
      (unless (and (fx= qwen-ops 8) (> qwen-dig 0))
        (error "Direction A live Qwen2.5 ModelSpec failed" qwen-summary qwen-ops qwen-dig))
      (engine-actor-call lpeer 'stop timeout: 5.0)
      (request-server-shutdown! local-st)
      (reset-server-shutdown!)

      ;; 3. Direction B2: Remote Multi-Process `:std/ensemble/network` Worker Repair!
      (let* ((tmp-dir (string-append "/tmp/kont-ms-repair-"
                                     (number->string (inexact->exact (floor (now-ms))))))
             (_ (create-directory* tmp-dir))
             (root-ks (make-memory-keystore %ms-rep-passphrase))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire (+ (current-time-seconds) 3600))
             (mk-cred
              (lambda (name)
                (let* ((ks-dir (string-append tmp-dir "/" name ".ks"))
                       (db-path (string-append tmp-dir "/" name ".ucan.sqlite"))
                       (ks (create-persistent-keystore ks-dir %ms-rep-passphrase))
                       (did (Keystore-generate-key! ks))
                       (cap (open-capability-context db-path ks)))
                  (CapabilityContext-add-root! cap root-did)
                  (CapabilityContext-add-output-anchor!
                    cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
                  (CapabilityContext-close cap)
                  (Closer-close ks)
                  (values ks-dir db-path did)))))
        (let-values (((w-ks w-db _w-did0) (mk-cred "worker-p17"))
                     ((c-ks c-db _c-did0) (mk-cred "coord-p17")))
          (let* ((wp (open-process
                       (list path: exe-path
                             arguments: (list "-:p4,max-heap=1G" "worker" "worker-p17" w-ks w-db mdir)
                             stdin-redirection: #f
                             stdout-redirection: #t
                             stderr-redirection: #f)))
                 (line (read-line wp)))
            (unless (and (string? line) (fx>= (string-length line) 6)
                         (equal? (substring line 0 6) "READY "))
              (error "Remote ModelSpec & SRFI-226 worker failed to start" line))
            (let* ((parts (string-split line #\space))
                   (w-did (list-ref parts 2))
                   (w-addr (string->address (list-ref parts 3)))
                   (cks (open-persistent-keystore c-ks %ms-rep-passphrase))
                   (cdid (car (Keystore-list-keys cks)))
                   (ccap (open-capability-context c-db cks))
                   (ehost (open-ensemble-actor-host cdid ccap))
                   (ahost (ensemble-host-actor-host ehost))
                   (router (start-cluster-router! ensemble-host: ehost))
                   (_conn (ensemble-host-connect! ehost w-did (list w-addr)))
                   (w-handle (Handle w-did "kontinuum-engine")))
              (cluster-call router ['register-worker "worker-p17" w-did w-handle "audit" #t])
              (let* ((remote-res
                      (verify-repair-result! 'remote-ensemble
                        (cluster-call router
                          ['generate-repairable "repair-remote-1" %ms-rep-prompt 32 %ms-rep-dfa-regex
                            "action\":\"" 6 "delete" #f 4 #t]
                          timeout: 30.0)))
                     (rstats (parameterize ((current-actor-host ahost))
                               (engine-actor-call w-handle ['stats] timeout: 10.0)))
                     (rlive (alist-get rstats 'live-cow-slabs -1)))
                (unless (fx= rlive 0)
                  (error "Remote worker leaked COW slabs!" rstats))
                (unless (equal? (alist-get local-res 'full-text) (alist-get remote-res 'full-text))
                  (error "0-ULP parity mismatch between local and remote repaired outputs!"
                         (alist-get local-res 'full-text) (alist-get remote-res 'full-text)))
                (parameterize ((current-actor-host ahost))
                  (engine-actor-call w-handle 'stop timeout: 5.0))
                (cluster-call router 'stop timeout: 5.0)
                (ensemble-host-close! ehost)
                (CapabilityContext-close ccap)
                (Closer-close cks)
                (process-status wp)
                (displayln
                  "MODEL_SPEC_AND_SRFI226_REPAIR_E2E_OK"
                  " | model_spec=" qwen-summary
                  " | mps_ext_ms=" (/ (round (* mps-ms 1000.0)) 1000.0)
                  " | audit_ms=" (/ (round (* aud-ms 1000.0)) 1000.0)
                  " | mps_speedup=" (/ (round (* speedup 100.0)) 100.0) "x"
                  " | max_diff=" (/ (round (* max-df 1000000.0)) 1000000.0)
                  " | local_repairs=" (alist-get local-res 'repairs-used)
                  " | retract_repairs=" (alist-get retract-res 'repairs-used)
                  " | remote_repairs=" (alist-get remote-res 'repairs-used)
                  " | reprefill_toks=" (alist-get remote-res 'reprefilled-prompt-tokens)
                  " | client_resubmits=" (alist-get remote-res 'client-resubmits)
                  " | ckpt_dfa=" (alist-get remote-res 'ckpt-dfa-state)
                  " | restored_dfa=" (alist-get remote-res 'restored-dfa-state)
                  " | rewind_us=" (inexact->exact (round (alist-get remote-res 'rewind-us)))
                  " | live_cow_slabs=" rlive
                  " | parity=0ULP_EXACT"
                  " | repaired_json=" (alist-get remote-res 'full-text))
                (exit 0)))))))))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "worker"))
    (run-worker-proc (list-ref args 1) (list-ref args 2) (list-ref args 3) (list-ref args 4)))
   (else
    (let ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
          (exe  (or (and (pair? (command-line)) (car (command-line)))
                    ".gerbil/bin/kontinuum-model-spec-repair-verify")))
      (run-coordinator exe mdir)))))
