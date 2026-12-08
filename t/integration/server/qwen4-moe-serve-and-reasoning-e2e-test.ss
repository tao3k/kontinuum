;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 7 / Phase 9 — Track 3 Full Vertical E2E Integration Test:
;;;   1. Modular POO `Profiles.inference` (`Qwen4MoeModelProfile.`,
;;;      `Qwen4MoeMxfp4ModelProfile.`, `Qwen4MoeSpecProfile.`, zero redundant
;;;      `inference-profiles` namespace) + `+spec-policy-hybrid-ssm-moe+`
;;;      derivation (`max-w <= 6`) via `profiles/inference/spec-profile.ss`.
;;;   2. `server/scheduler-plane/runtime-profile.ss` frontier lookahead hook registration
;;;      (`register-frontier-lookahead-hook!`) firing cleanly on live frontier
;;;      proposals without breaking architectural boundaries.
;;;   3. Live main-engine `qwen4_moe` GGUF (`Q4_0`/`MXFP4`) + Safetensors
;;;      `kont_model_load` & `kont_engine_submit` + native 1L MTP on CPU and
;;;      Live Apple Silicon Metal (`c-kont-verify-qwen4-moe-full-metal-0ulp`
;;;      & `c-kont-verify-qwen4-moe-engine-submit-0ulp`), with guaranteed cleanup.
;;;   4. Top-level Yuanxu `Reasoning` domain (`reasoning/ascent-think/`)
;;;      `<think> ... </think> final answer` token streaming, structured
;;;      deduction hook execution, forced draft staging, and zero `server/`
;;;      import boundary verification.
;;;   5. OpenAI `/v1/chat/completions` streaming SSE + `qwen4_moe` GGUF +
;;;      Ascent-Think `<think>` reasoning vs assistant answer delta lifecycle.

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        (only-in :std/io open-buffered-reader open-buffered-writer
                 BufferedWriter-write-string-utf8 BufferedWriter-flush
                 get-memory-output-string-utf8)
        (only-in :std/encoding/json string->json json->string JSONReadOptions)
        (only-in :std/net/http/server make-Request)
        (only-in :clan/poo/object .def .get .@ .has? .call)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-model-props
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/csrc/ffi-verify
        :tao3k/kontinuum/models/profile/binding-core
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/reasoning/ascent-think/deduction
        :tao3k/kontinuum/reasoning/ascent-think/stream
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/speculative-plane/spec-tree-actors
        :tao3k/kontinuum/server/speculative-plane/draft-provider
        :tao3k/kontinuum/server/kv-tiering-plane/moe-strata-cache
        :tao3k/kontinuum/server/scheduler-plane/runtime-profile
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export qwen4-moe-serve-and-reasoning-e2e-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-type path) 'directory)
      (begin
        (for-each (lambda (n) (%rm-rf! (string-append path "/" n))) (directory-files path))
        (delete-directory path))
      (delete-file path))))

(def (%with-fresh-tmp-dir tag proc)
  (let ((dir (string-append "/tmp/kont-qwen4-e2e-" tag "-"
                            (number->string (getpid)) "-"
                            (number->string (inexact->exact (floor (* (now-s) 1000.0)))))))
    (unwind-protect (proc dir) (%rm-rf! dir))))

(def (%str-contains? hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (and (fx> nl 0) (fx<= nl hl)
         (let lp ((i 0))
           (cond ((fx> (fx+ i nl) hl) #f)
                 ((string=? (substring hay i (fx+ i nl)) needle) #t)
                 (else (lp (fx+ i 1))))))))

(def (%datum-mentions-server? x)
  (cond ((pair? x) (or (%datum-mentions-server? (car x)) (%datum-mentions-server? (cdr x))))
        ((symbol? x) (%str-contains? (symbol->string x) "server/"))
        ((string? x) (%str-contains? x "server/"))
        (else #f)))

(def (%file-imports-server? path)
  (call-with-input-file path
    (lambda (p)
      (let lp ()
        (let ((form (read p)))
          (cond ((eof-object? form) #f)
                ((and (pair? form) (eq? (car form) 'import) (%datum-mentions-server? (cdr form))) #t)
                (else (lp))))))))

(def %sse-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%write-sse-reasoning-chunk! writer req-id piece model-name)
  (let* ((choice (hash ("index" 0) ("delta" (hash ("reasoning_content" piece))) ("finish_reason" #!void)))
         (chunk  (hash ("id" req-id) ("object" "chat.completion.chunk")
                       ("created" (now-epoch-s)) ("model" model-name) ("choices" (list choice)))))
    (BufferedWriter-write-string-utf8 writer (string-append "data: " (json->string chunk) "\n\n"))
    (BufferedWriter-flush writer)))

(def (%split-sse-frames raw)
  (let ((n (string-length raw)))
    (let lp ((pos 0) (acc '()))
      (if (fx>= pos n)
        (reverse acc)
        (let find ((i pos))
          (cond
           ((fx> (fx+ i 2) n) (reverse (cons (substring raw pos n) acc)))
           ((and (char=? (string-ref raw i) #\newline) (char=? (string-ref raw (fx+ i 1)) #\newline))
            (lp (fx+ i 2) (cons (substring raw pos (fx+ i 2)) acc)))
           (else (find (fx+ i 1)))))))))

(def (%mk-moe-hook-env)
  (let* ((tok-path (string-append "/tmp/kont-q4-e2e-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000.0)))) ".json"))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display
                  "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],\"model\":{\"type\":\"BPE\",\"vocab\":{\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7},\"merges\":[]}}"
                  op))))
         (tok (unwind-protect (c-kont-tok-load tok-path)
                (when (file-exists? tok-path) (delete-file tok-path))))
         (V (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create-gqa-moe 2 32 4 2 1 8 2 32 32 V 4 9073))
         (bpb (c-kont-model-kv-block-bytes m))
         (a (c-kont-arena-create 32 bpb))
         (eng (c-kont-engine-create "cpu" m a 16 32))
         (bctx (c-kont-batch-ctx-create m 16 32))
         (bctx-pf (c-kont-batch-ctx-create m 16 32))
         (radix (radix-create a 64))
         (st (make-server-state
               "qwen4-moe-hook-probe" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
               8 32 32 bpb 4 16 (make-hash-table) (make-hash-table)
               (make-live-fact-store) (create-graph-kv-store) #f
               (make-mutex 'kont-q4-e2e-q) (make-condition-variable 'kont-q4-e2e-q) '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "native_0ulp" #t 1 '() '() (make-atomic-fxbox 0) #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st tok m a eng bctx bctx-pf radix)))

(def qwen4-moe-serve-and-reasoning-e2e-test
  (test-suite "ADR-0073 Phase 7 Track 3: Qwen4-MoE Vertical Serve + Reasoning E2E"

    (test-case "1. Modular Profiles Qwen4-MoE + Speculation Policy Derivation"
      (check (.has? Profiles inference) => #t)
      (check (.has? Profiles inference-profiles) => #f)
      (let* ((q4    Qwen4MoeModelProfile.)
             (q4mx  Qwen4MoeMxfp4ModelProfile.)
             (q4ptq Qwen4MoePtq1ModelProfile.)
             (q4sp  Qwen4MoeSpecProfile.)
             (low-m (.call q4 .lower))
             (low-s (.call q4sp .lower))
             (derived (derive-spec-policy-from-geometry
                        (.@ q4 decoupled-ssm?) (.@ q4 ssm-slot-bytes)
                        (.@ q4sp ssm-ring-max-mib) 0 (.@ q4 n-routed-experts))))
        ;; 40L = 10 x (3 GDN + 1 QSA), 1 PLE layer (layers.1), 256E Top-8 + shared, native 1L MTP
        (check (.@ q4 profile-id) => 'qwen4-35b-a3b-moe)
        (check (.@ q4 family) => 'qwen4-moe)
        (check (.@ q4 state-kind) => 'ssm-snapshot)
        (check (.@ q4 decoupled-ssm?) => #t)
        (check (.@ q4 weight-dtype) => 'q4_0)
        (check (.@ q4mx weight-dtype) => 'mxfp4)
        (check (.@ q4ptq weight-dtype) => 'ptq1_0)
        (check (.@ q4 n-layers) => 40)
        (check (fxmodulo (.@ q4 n-layers) 4) => 0)
        (check (.@ q4 qsa-compress-ratio) => 4)
        (check (.@ q4 hc-count) => 4)
        (check (.@ q4 zero-centered-rmsnorm?) => #t)
        (check (.@ q4 ple-layer-ids) => '(1))
        (check (.@ q4 ple-seed) => 1234)
        (check (.@ q4 ple-hot-cap-mb) => 256)
        (check (.@ q4 n-routed-experts) => 256)
        (check (.@ q4 n-experts-per-tok) => 8)
        (check (.@ q4 moe-ffn-dim) => 512)
        (check (.@ q4 shared-ffn-dim) => 512)
        (check (.@ q4 has-mtp-head?) => #t)
        (check (.@ q4 mtp-layers) => 1)
        (check (eq? (.call q4 .validate) q4) => #t)
        (check (eq? (.call q4mx .validate) q4mx) => #t)
        (check (eq? (.call q4sp .validate) q4sp) => #t)
        (check (model-profile-desc? low-m) => #t)
        (check (model-profile-desc-n-layers low-m) => 40)
        (check (model-profile-desc-decoupled-ssm? low-m) => #t)
        ;; Speculation policy derivation -> +spec-policy-hybrid-ssm-moe+ with max-w <= 6
        (check (spec-policy-desc-id derived) => (spec-policy-desc-id +spec-policy-hybrid-ssm-moe+))
        (check (fx<= (spec-policy-desc-max-w derived) 6) => #t)
        (check (spec-policy-desc-max-w derived) => 6)
        (check (spec-policy-desc-w-candidates derived) => '(2 4 6))
        (check (spec-policy-desc-max-verify-rows derived) => 64)
        (check (spec-policy-desc-ssm-ring-max-mib derived) => 256)
        (check (fx<= (spec-policy-desc-max-w low-s) 6) => #t)
        (check (validate-spec-policy! low-s (.@ q4 ssm-slot-bytes)) => #t)
        (check (> (spec-policy-digest-fnv64 derived 22 1) 0) => #t)))

    (test-case "2. server/scheduler-plane/runtime-profile.ss frontier lookahead hook fires cleanly"
      (reset-server-runtime-profile!)
      (reset-draft-provider-metrics!)
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-moe-hook-env)))
        (unwind-protect
          (let* ((_ (install-live-moe-strata-cache! 2 8 2 4096))
                 (cp (install-server-runtime-profile! st))
                 (hp (runtime-profile-health-payload))
                 (prov (make-draft-provider
                         'qwen4-e2e-probe 'external
                         (lambda (_st _req _pos _mw _mb f)
                           (let* ((n1 (spec-tree-atomic-append! f 0 1))
                                  (n2 (if (fx> n1 0) (spec-tree-atomic-append! f n1 2) -1)))
                             (values 1 (if (fx> n2 0) 2 1)))))))
            (check (compiled-runtime-profile? cp) => #t)
            (check (validate-compiled-runtime-profile cp) => 'ok)
            (check (hash-get hp "installed") => #t)
            (check (fx> (c-kont-model-n-routed-experts m) 0) => #t)
            (register-external-draft-provider! prov)
            (let-values (((req _plen) (build-gen-req st "q4-hook-1" "abc" 8 #f #f #f #f #f #f #f "q4-e2e" 6 2 0 #f #f)))
              (let-values (((_f nb drafted pid) (draft-provider-propose-frontier! st req 3 6 0 1 2)))
                (check nb => 1)
                (check drafted => 2)
                (check pid => 'qwen4-e2e-probe)
                (check (hash-get (draft-provider-telemetry) "lookahead_hook_fires") => 1)))
            (let ((seen-drafted 0) (seen-pid #f))
              (register-frontier-lookahead-hook!
                (lambda (_f d p) (set! seen-drafted (fx+ seen-drafted d)) (set! seen-pid p)))
              (let-values (((req _plen) (build-gen-req st "q4-hook-2" "abc" 8 #f #f #f #f #f #f #f "q4-e2e" 6 2 0 #f #f)))
                (draft-provider-propose-frontier! st req 3 6 0 1 2)
                (check seen-drafted => 2)
                (check seen-pid => 'qwen4-e2e-probe)
                (check (hash-get (draft-provider-telemetry) "lookahead_hook_fires") => 2)
                (reset-server-runtime-profile!)
                (draft-provider-propose-frontier! st req 3 6 0 1 2)
                (check seen-drafted => 2)
                (check (hash-get (draft-provider-telemetry) "lookahead_hook_fires") => 2))))
          (begin
            (unregister-external-draft-provider!)
            (reset-server-runtime-profile!)
            (shutdown-live-moe-strata-cache!)
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx-pf)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (c-kont-arena-destroy a)
            (c-kont-model-destroy m)
            (c-kont-tok-destroy tok)))))

    (test-case "3. Live Main-Engine qwen4_moe Q4_0/MXFP4 GGUF + 1L MTP (CPU & Live Apple Silicon Metal)"
      (%with-fresh-tmp-dir "cpu"
        (lambda (tmp-cpu)
          (check (c-kont-verify-qwen4-moe-engine-submit-0ulp tmp-cpu "cpu") => 1)))
      (when (> (c-kont-metal-generated-shader-digest "qwen4_moe") 0)
        (check (c-kont-verify-qwen4-moe-full-metal-0ulp) => 1)
        (%with-fresh-tmp-dir "metal"
          (lambda (tmp-mtl)
            (check (c-kont-verify-qwen4-moe-engine-submit-0ulp tmp-mtl "metal") => 1)))))

    (test-case "4. Top-Level Reasoning/ascent-think <think> Stream, Deduction Hook & Zero server/ Imports"
      ;; Confirm top-level Yuanxu Reasoning domain mount & strict zero-server/ import separation.
      (check (.has? Reasoning ascent-think) => #t)
      (for-each
        (lambda (f) (when (file-exists? f) (check (%file-imports-server? f) => #f)))
        '("reasoning/ascent-think/deduction.ss"
          "reasoning/ascent-think/stream.ss"
          "reasoning/ascent-think/objects.ss"
          "reasoning/ascent-think/interface.ss"
          "reasoning/ascent-think/types.ss"))
      (let* ((nat-req "q4-e2e-natural-think")
             (ded-req "q4-e2e-deduced-think")
             (tok-pieces '#("<think>" " verifying " "fact(q4_step, routed_ok, true)" " </think>" " final answer"))
             (decode-fn (lambda (tid) (vector-ref tok-pieces tid)))
             (encode-fn (lambda (_txt) '#(901 902 903)))
             (hook-events '())
             (nat-spec (make-ascent-think-spec '() '() '() '((q4_step unresolved_goal true))))
             (ded-spec (make-ascent-think-spec
                         '()
                         '((routed_ok ready_to_answer) (ready_to_answer goal_verified))
                         '((routed_ok corrupted))
                         '((q4_step goal_verified true)))))
        (check (ascent-decide-from-receipts '(0 1 2 3) '((0 1)) '((1 2)) '(0)) => 'forced-yes)
        (unwind-protect
          (begin
            (reset-ascent-think-coprocessor-metrics!)
            (set-ascent-think-effect-dispatcher! try-perform!)
            (install-live-ascent-think-coprocessor!)
            ;; 4a. Natural `<think> ... </think> final answer` boundary state transitions.
            (let ((st-nat (attach-req-ascent-think-stream! nat-req nat-spec #f)))
              (check (ascent-think-stream-in-think? st-nat) => #f)
              (check (ascent-think-stream-closed? st-nat) => #f)
              (check (ascent-think-observe-live-token! nat-req 0 decode-fn encode-fn) => 'continue)
              (check (ascent-think-stream-in-think? st-nat) => #t)
              (check (ascent-think-observe-live-token! nat-req 1 decode-fn encode-fn) => 'continue)
              (check (ascent-think-observe-live-token! nat-req 3 decode-fn encode-fn) => 'continue)
              (check (ascent-think-stream-in-think? st-nat) => #f)
              (check (ascent-think-stream-closed? st-nat) => #t)
              (check (ascent-think-observe-live-token! nat-req 4 decode-fn encode-fn) => 'closed))
            ;; 4b. Structured deduction + SRFI-226 hook + forced `</think>` draft staging (max-w <= 6).
            (let ((st-ded (attach-req-ascent-think-stream! ded-req ded-spec #f))
                  (ht (make-effect-handler-table
                        (cons 'ascent-subgoal-solved
                              (make-tail-effect-handler
                                (lambda (vd)
                                  (set! hook-events
                                    (cons (cons (ascent-think-verdict-action vd)
                                                (ascent-think-verdict-conclusion-text vd))
                                          hook-events))
                                  vd)))))
                  (sbuf (make-s32vector 6 0)))
              (check (ascent-think-observe-live-token! ded-req 0 decode-fn encode-fn) => 'continue)
              (check (ascent-think-stream-in-think? st-ded) => #t)
              (let ((r (with-effect-handlers ht
                         (lambda () (ascent-think-observe-live-token! ded-req 2 decode-fn encode-fn)))))
                (check (or (eq? r 'probe-dispatched) (eq? r 'short-circuit-think)) => #t))
              (with-effect-handlers ht (lambda () (ascent-think-await-pending! ded-req encode-fn)))
              (check (ascent-think-stream-closed? st-ded) => #t)
              (check (ascent-think-stream-in-think? st-ded) => #f)
              (check (ascent-think-stream-extracted-facts st-ded) => '((q4_step routed_ok true)))
              (check (length hook-events) => 1)
              (check (caar hook-events) => 'short-circuit-think)
              (check (%str-contains? (cdar hook-events) "</think>") => #t)
              (check (ascent-think-stage-forced-drafts! ded-req 6 sbuf) => 3)
              (check (s32vector-ref sbuf 0) => 901)
              (check (s32vector-ref sbuf 1) => 902)
              (check (s32vector-ref sbuf 2) => 903)
              (check (ascent-think-observe-live-token! ded-req 4 decode-fn encode-fn) => 'closed)
              (check (hash-get (ascent-think-coprocessor-telemetry) "domain") => "reasoning/ascent-think")))
          (begin
            (detach-req-ascent-think-stream! nat-req)
            (detach-req-ascent-think-stream! ded-req)
            (shutdown-live-ascent-think-coprocessor!)
            (set-ascent-think-effect-dispatcher! #f)))))

    (test-case "5. OpenAI /v1/chat/completions Streaming SSE + qwen4_moe GGUF + Ascent-Think Reasoning"
      (check (canonical-client-route? "/v1/chat/completions") => #t)
      (check (assert-admitted-server-route! "/v1/chat/completions") => "/v1/chat/completions")
      (let* ((raw-req
              (string-append
                "{\"model\":\"Qwen/Qwen4-35B-A3B\",\"stream\":true,\"max_tokens\":16,"
                "\"stream_options\":{\"include_usage\":true},\"stop\":[\"<|im_end|>\"],"
                "\"messages\":[{\"role\":\"system\",\"content\":\"Think in <think>...</think> then answer.\"},"
                "{\"role\":\"user\",\"content\":\"Verify qwen4_moe GGUF route.\"}]}"))
             (_ (check (strict-json-object-valid? raw-req) => #t))
             (http-req (make-Request #f "HTTP/1.1" "POST" '(("Content-Type" . "application/json"))
                                     (open-buffered-reader raw-req) #f #f))
             (req-obj (read-request-json http-req))
             (_ (check (validate-canonical-generate-request req-obj) => #f))
             (model (json-get req-obj "model"))
             (stream? (eq? (json-get req-obj "stream") #t))
             (max-toks (json-get req-obj "max_tokens"))
             (inc-usage? (eq? (json-get (json-get req-obj "stream_options") "include_usage") #t))
             (stops (parse-stop-sequences req-obj))
             (prompt (format-chat-prompt (json-get req-obj "messages") #f "qwen3"))
             (q4   Qwen4MoeModelProfile.)
             (q4sp Qwen4MoeSpecProfile.)
             (req-id "chatcmpl-qwen4-moe-sse-e2e")
             (pieces '#("<think>" "Checking qwen4_moe route: " "fact(q4_moe, routed_ok, true)"
                        "</think>" "Qwen4-35B-A3B" " GGUF" " verified." "<|im_end|>"))
             (dec-fn (lambda (tid) (vector-ref pieces tid)))
             (enc-fn (lambda (_txt) '#(901 902)))
             (spec (make-ascent-think-spec '() '((routed_ok route_checked)) '() '((q4_moe unresolved true))))
             (writer (open-buffered-writer #f)))
        (check model => "Qwen/Qwen4-35B-A3B")
        (check stream? => #t)
        (check max-toks => 16)
        (check inc-usage? => #t)
        (check stops => '("<|im_end|>"))
        (check (%str-contains? prompt "<|im_start|>assistant\n") => #t)
        (check (.@ q4 family) => 'qwen4-moe)
        (check (fx<= (spec-policy-desc-max-w (.call q4sp .lower)) 6) => #t)
        (%with-fresh-tmp-dir "sse-q4"
          (lambda (tmp-dir) (check (c-kont-verify-qwen4-moe-engine-submit-0ulp tmp-dir "cpu") => 1)))
        (unwind-protect
          (begin
            (set-ascent-think-effect-dispatcher! try-perform!)
            (install-live-ascent-think-coprocessor!)
            (let ((st (attach-req-ascent-think-stream! req-id spec #f))
                  (n-gen 0) (flushed-pos 0) (stop-reason 'length))
              (let lp ((i 0))
                (when (and (fx< i (vector-length pieces)) (fx< n-gen max-toks))
                  (let ((piece (vector-ref pieces i)))
                    (if (find-earliest-stop-index piece stops)
                      (set! stop-reason 'stop)
                      (let* ((was-in? (ascent-think-stream-in-think? st))
                             (was-closed? (ascent-think-stream-closed? st))
                             (act (ascent-think-observe-live-token! req-id i dec-fn enc-fn))
                             (_ (when (eq? act 'probe-dispatched)
                                  (ascent-think-await-pending! req-id enc-fn)))
                             (now-in? (ascent-think-stream-in-think? st)))
                        (set! n-gen (fx+ n-gen 1))
                        (cond
                         ((and was-in? now-in?)
                          (%write-sse-reasoning-chunk! writer req-id piece model))
                         (was-closed?
                          (write-sse-chunk! writer req-id piece model 0 #t)
                          (set! flushed-pos (fx+ flushed-pos 1))
                          (ascent-think-advance-floors! req-id flushed-pos 0)))
                        (lp (fx+ i 1)))))))
              (check stop-reason => 'stop)
              (check (ascent-think-stream-closed? st) => #t)
              (check (ascent-think-stream-extracted-facts st) => '((q4_moe routed_ok true)))
              (check (fx> (ascent-think-unified-rewind-floor req-id) 0) => #t)
              (check (ascent-think-request-rewind! req-id 0) => 'unresolved)
              (let ((kont-meta (hash ("profile_family" "qwen4-moe") ("extracted_facts" 1)))
                    (usage-obj (and inc-usage?
                                    (hash ("prompt_tokens" 12) ("completion_tokens" n-gen)
                                          ("total_tokens" (fx+ 12 n-gen))))))
                (write-sse-meta-chunk! writer req-id stop-reason kont-meta model usage-obj 0 #t)
                (write-sse-done! writer))))
          (begin
            (detach-req-ascent-think-stream! req-id)
            (shutdown-live-ascent-think-coprocessor!)
            (set-ascent-think-effect-dispatcher! #f)))
        (let* ((wire (get-memory-output-string-utf8 writer #t))
               (frames (%split-sse-frames wire))
               (nf (length frames))
               (r-buf "") (a-buf "") (saw-answer? #f) (last-obj #f))
          (check (string-suffix? wire "data: [DONE]\n\n") => #t)
          (check nf => 7)
          (check (list-ref frames (fx- nf 1)) => "data: [DONE]\n\n")
          (let vlp ((xs frames) (idx 0))
            (when (pair? xs)
              (let ((fr (car xs)))
                (check (string-prefix? fr "data: ") => #t)
                (check (string-suffix? fr "\n\n") => #t)
                (unless (fx= idx (fx- nf 1))
                  (let* ((body (substring fr 6 (fx- (string-length fr) 2)))
                         (_ (check (strict-json-object-valid? body) => #t))
                         (obj (string->json body %sse-json-opts))
                         (ch0 (car (json-get obj "choices")))
                         (delta (json-get ch0 "delta"))
                         (rc (json-get delta "reasoning_content"))
                         (ct (json-get delta "content")))
                    (check (json-get obj "object") => "chat.completion.chunk")
                    (check (json-get obj "model") => model)
                    (check (json-get obj "id") => req-id)
                    (check (and (string? rc) (string? ct)) => #f)
                    (when (string? rc)
                      (check saw-answer? => #f)
                      (set! r-buf (string-append r-buf rc)))
                    (when (string? ct)
                      (set! saw-answer? #t)
                      (set! a-buf (string-append a-buf ct)))
                    (set! last-obj obj)))
                (vlp (cdr xs) (fx+ idx 1)))))
          (check r-buf => "Checking qwen4_moe route: fact(q4_moe, routed_ok, true)")
          (check a-buf => "Qwen4-35B-A3B GGUF verified.")
          (check (%str-contains? a-buf "<think>") => #f)
          (check (%str-contains? a-buf "</think>") => #f)
          (check (json-get (car (json-get last-obj "choices")) "finish_reason") => "stop")
          (check (json-get (json-get last-obj "kontinuum") "profile_family") => "qwen4-moe")
          (check (json-get (json-get last-obj "usage") "completion_tokens") => 7)))

    (test-case "6. Zero-C-Edit New Model Onboarding: Alien Hybrid HC+GDN+QSA+PLE+MoE POO Profile (CPU & Live Metal)"
      (let ((has-op? (lambda (plan code)
                       (let lp ((xs (compiled-plan-ops plan)))
                         (cond ((null? xs) #f)
                               ((fx= (plan-op-opcode (car xs)) code) #t)
                               (else (lp (cdr xs))))))))
        (dynamic-wind
          void
          (lambda ()
            (c-kont-weight-binding-reset)
            ;; 6a. Canonical Qwen4-MoE WBT compiles, installs with exact FNV-64 parity, and resets cleanly.
            (let* ((def-dig (weight-binding-entries-digest-fnv64 +universal-default-weight-bindings+ 0))
                   (q4-wbt  (qwen4-moe-weight-binding-table Qwen4MoeModelProfile. 1))
                   (q4-ents (compiled-weight-binding-table-entries q4-wbt))
                   (q4-buf  (pack-weight-binding-entries-u8 q4-ents))
                   (q4-dig  (compiled-weight-binding-table-digest-fnv64 q4-wbt))
                   (q4-mf   (compiled-weight-binding-table-meta-flags q4-wbt))
                   (q4-cnt  (length q4-ents)))
              (check (validate-compiled-weight-binding-table q4-wbt) => '())
              (check (fx<= q4-cnt +wbt-max-entries+) => #t)
              (check (weight-role->id 'hc-attn-norm) => 49)
              (check (weight-role->id 'moe-sh-gate-sc) => 65)
              (check (c-kont-weight-binding-install-u8 q4-buf (u8vector-length q4-buf) q4-cnt q4-mf 1 q4-dig) => 1)
              (check (c-kont-weight-binding-active-digest) => q4-dig)
              (check (c-kont-weight-binding-active-entry-count) => q4-cnt)
              (check (c-kont-weight-binding-active-generation) => 1)
              (check (c-kont-weight-binding-active-meta-flags) => q4-mf)
              (c-kont-weight-binding-reset)
              (check (c-kont-weight-binding-active-generation) => 0)
              (check (c-kont-weight-binding-active-digest) => def-dig)

              ;; 6b. Brand-new unseen Scheme POO profile with custom renamed tensor schema (zero C edits).
              (let* ((ae1 (override-weight-binding-entries
                            +hc-qsa-ple-weight-bindings+ 'attn-q
                            (weight-binding-entry 'attn-q 'gqa-only 'split-q-gate +wflag-required+
                                                  "model.layers.%u.self_attn.x_q_prj.weight"
                                                  "model.layers.%u.self_attn.x_q_prj.weight")
                            #f))
                     (ae2 (override-weight-binding-entries
                            ae1 'hc-final-norm
                            (weight-binding-entry 'hc-final-norm 'global 'identity (fxior +wflag-required+ +wflag-vector+)
                                                  "model.hyper_connection_mixer.x_hc_nrm.weight"
                                                  "model.hyper_connection_mixer.x_hc_nrm.weight")
                            #f)))
                (.def (AlienHybridHcMoeProfile. @ Qwen4MoeModelProfile.)
                  profile-id: 'alien-hybrid-hc-gdn-qsa-moe
                  family: 'alien-hybrid-hc-moe
                  n-layers: 4
                  ple-layer-ids: '(1)
                  qsa-every: 4
                  weight-bindings: ae2)
                (check (eq? (.call AlienHybridHcMoeProfile. .validate) AlienHybridHcMoeProfile.) => #t)
                (let* ((a-wbt  (qwen4-moe-weight-binding-table AlienHybridHcMoeProfile. 7))
                       (a-ents (compiled-weight-binding-table-entries a-wbt))
                       (a-buf  (pack-weight-binding-entries-u8 a-ents))
                       (a-dig  (compiled-weight-binding-table-digest-fnv64 a-wbt))
                       (a-mf   (compiled-weight-binding-table-meta-flags a-wbt))
                       (a-cnt  (length a-ents)))
                  (check (validate-compiled-weight-binding-table a-wbt) => '())
                  (check (= a-dig q4-dig) => #f)
                  ;; Forged digest MUST fail closed without mutating active table.
                  (check (c-kont-weight-binding-install-u8 a-buf (u8vector-length a-buf) a-cnt a-mf 7 (bitwise-xor a-dig 1)) => 0)
                  (check (c-kont-weight-binding-active-generation) => 0)
                  ;; Valid Alien WBT installs cleanly with exact FNV-64 parity.
                  (check (c-kont-weight-binding-install-u8 a-buf (u8vector-length a-buf) a-cnt a-mf 7 a-dig) => 1)
                  (check (c-kont-weight-binding-active-digest) => a-dig)
                  (check (c-kont-weight-binding-active-entry-count) => a-cnt)
                  (check (c-kont-weight-binding-active-generation) => 7))

                ;; 6c. Compile Plan Bytecode (40L Qwen4 + 4L Alien GPU fused & CPU unfused) -> live engine install.
                (let* ((q4-p40  (qwen4-moe-plan-program Qwen4MoeModelProfile. 40 'apple-metal #t 'mixed 1))
                       (a-plan  (qwen4-moe-plan-program AlienHybridHcMoeProfile. 4 'apple-metal #t 'mixed 2))
                       (a-cpu   (qwen4-moe-plan-program AlienHybridHcMoeProfile. 4 'cpu-c11 #t 'mixed 3)))
                  (check (verify-plan-liveness-and-custody (compiled-plan-ops q4-p40) 40 #t) => 'ok)
                  (check (compiled-plan-unrolled? q4-p40) => #t)
                  (check (fx> (compiled-plan-fused-saved-ops q4-p40) 0) => #t)
                  (check (has-op? q4-p40 +plan-op-gdn-moe-super-run+) => #t)
                  (check (has-op? q4-p40 +plan-op-qsa-post-moe-fused+) => #t)
                  (check (verify-plan-liveness-and-custody (compiled-plan-ops a-plan) 4 #t) => 'ok)
                  (check (has-op? a-plan +plan-op-hc-pre-mix+) => #t)
                  (check (has-op? a-plan +plan-op-ple-gather-proj+) => #t)
                  (check (has-op? a-plan +plan-op-gdn-moe-super-run+) => #t)
                  (check (has-op? a-plan +plan-op-qsa-prep-index+) => #t)
                  (check (has-op? a-plan +plan-op-qsa-post-moe-fused+) => #t)
                  (check (verify-plan-liveness-and-custody (compiled-plan-ops a-cpu) 4 #t) => 'ok)
                  (check (has-op? a-cpu +plan-op-hc-post-inject+) => #t)
                  (check (has-op? a-cpu +plan-op-qsa-sparse-attn+) => #t)
                  (let* ((m   (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 64 4 9404))
                         (a   (c-kont-arena-create 32 (c-kont-model-kv-block-bytes m)))
                         (_   (when (fx= (c-kont-model-ssm-decoupled m) 1)
                                (c-kont-arena-attach-ssm-pool a 16 (c-kont-model-ssm-pool-slot-bytes m))))
                         (eng (c-kont-engine-create "cpu" m a 8 32)))
                    (unwind-protect
                      (begin
                        ;; Forged Plan Bytecode digest MUST fail closed on C11 engine!
                        (check (c-kont-engine-install-plan-bytecode-u32
                                 eng 2 1 (compiled-plan-u32-words a-plan) (compiled-plan-op-count a-plan)
                                 4 2 (compiled-plan-fused-saved-ops a-plan) (bitwise-xor (compiled-plan-digest a-plan) 1))
                               => 0)
                        ;; Exact digest of fused HC+PLE+GDN+QSA Plan Bytecode installs cleanly!
                        (check (c-kont-engine-install-plan-bytecode-u32
                                 eng 2 1 (compiled-plan-u32-words a-plan) (compiled-plan-op-count a-plan)
                                 4 2 (compiled-plan-fused-saved-ops a-plan) (compiled-plan-digest a-plan))
                               => 1)
                        (check (= (c-kont-engine-active-plan-digest eng) (compiled-plan-digest a-plan)) => #t)
                        (check (c-kont-engine-active-plan-op-count eng) => (compiled-plan-op-count a-plan))
                        (check (c-kont-engine-active-plan-scheme-owned eng) => 1)
                        (check (c-kont-engine-active-plan-unrolled-layers eng) => 1)
                        ;; Unfused CPU Plan Bytecode (validating HC_POST_INJECT & QSA_SPARSE_ATTN) installs cleanly!
                        (check (c-kont-engine-install-plan-bytecode-u32
                                 eng 2 1 (compiled-plan-u32-words a-cpu) (compiled-plan-op-count a-cpu)
                                 4 3 (compiled-plan-fused-saved-ops a-cpu) (compiled-plan-digest a-cpu))
                               => 1)
                        (check (= (c-kont-engine-active-plan-digest eng) (compiled-plan-digest a-cpu)) => #t))
                      (begin
                        (c-kont-engine-destroy eng)
                        (c-kont-arena-destroy a)
                        (c-kont-model-destroy m)))))))
            ;; Restore default WBT and run live CPU + Metal 0-ULP Qwen4-MoE verifiers cleanly.
            (c-kont-weight-binding-reset)
            (%with-fresh-tmp-dir "alien-cpu"
              (lambda (tmp-dir)
                (check (c-kont-verify-qwen4-moe-engine-submit-0ulp tmp-dir "cpu") => 1)))
            (when (> (c-kont-metal-generated-shader-digest "qwen4_moe") 0)
              (check (c-kont-verify-qwen4-moe-full-metal-0ulp) => 1)))
          (lambda ()
            (c-kont-weight-binding-reset))))))))
