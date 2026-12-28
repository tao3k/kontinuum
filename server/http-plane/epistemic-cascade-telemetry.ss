;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/epistemic-cascade-telemetry
;;; Feature:   Open-Cardinality HTTP Epistemic Cascade 128B `still`-Slab
;;;            Amplification Telemetry & Zero-Hop OpenAI JSON/SSE Emitters.
;;;
;;; Extensible across arbitrary epistemic regimes (L0 exact, symbolic
;;; fast-weight, M-Cone hole fill, Byte-DFA forced span, progressive `.kbp`
;;; bit-plane, JEPA duplex, JEPA-WEAVE cluster/gateway) with ZERO hardcoded
;;; cardinal tier ceiling, ZERO C/FFI imports, and ZERO raw OS mutexes.

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/epistemic-wire-codec)

(export
  default-http-epistemic-cascade-telemetry-sink
  HttpEpistemicCascadeCollector.
  reset-http-epistemic-cascade-telemetry!
  http-epistemic-cascade-telemetry-snapshot
  http-epistemic-cascade-telemetry-hash
  http-epistemic-cascade-distill-fault-count
  record-http-epistemic-cascade-metrics!
  invoke-epistemic-distill-hook-accounted!
  make-cascade-sync-emitter-iface
  make-openai-completion-json-payload
  estimate-cascade-tokens
  emit-openai-direct-response!
  extract-zero-gpu-canonical-prompt)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open-Cardinality 128B `still`-Slab Cascade Amplification Telemetry ────

;; Slots:
;;   0=l0-exact-hits        1=symbolic-full-hits   2=mcone-hole-hits
;;   3=dfa-span-hits        4=progressive-kbp-hits 5=tokens-emitted
;;   6=gpu-waves            7=dram-bytes-read      8=dram-bytes-saved
;;   9=sse-watermark-sum   10=dred-aborts         11=fallback-misses
;;  12=distill-hook-faults 13=jepa-cluster-hits
(def default-http-epistemic-cascade-telemetry-sink
  (make-still-telemetry-sink
    16
    '(http-cascade-l0-exact-hits
      http-cascade-symbolic-full-hits
      http-cascade-mcone-hole-hits
      http-cascade-dfa-span-hits
      http-cascade-progressive-kbp-hits
      http-cascade-total-tokens-emitted
      http-cascade-total-gpu-waves
      http-cascade-total-dram-bytes-read
      http-cascade-total-dram-bytes-saved
      http-cascade-sse-flushed-watermark-sum
      http-cascade-dred-aborts
      http-cascade-fallback-misses
      http-cascade-distill-hook-faults
      http-cascade-jepa-cluster-hits)))

(.def (HttpEpistemicCascadeCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'http-epistemic-cascade-telemetry
  implementation-name: 'still-slab-backed-http-epistemic-cascade-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-http-epistemic-cascade-telemetry-sink)
(force-object HttpEpistemicCascadeCollector.)

(def (reset-http-epistemic-cascade-telemetry!) => :void
  (telemetry-sink-reset! default-http-epistemic-cascade-telemetry-sink)
  (void))

(def (%read-cascade-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-http-epistemic-cascade-telemetry-sink idx)))
    s))

(def (%regime->slot regime) => :fixnum
  (cond
    ((fixnum? regime) regime)
    ((eq? regime 'l0-exact) 0)
    ((eq? regime 'symbolic-full) 1)
    ((eq? regime 'mcone-hole) 2)
    ((eq? regime 'dfa-span) 3)
    ((eq? regime 'progressive-kbp) 4)
    ((eq? regime 'jepa-cluster-weave) 13)
    (else 4)))

(def (record-http-epistemic-cascade-metrics! regime
                                             (tokens : :fixnum)
                                             (gpu-waves : :fixnum)
                                             (dram-read : :fixnum)
                                             (dram-saved : :fixnum)
                                             (sse-watermark : :fixnum := 0)
                                             (dred-abort? : :boolean := #f)) => :void
  (let ((slot (%regime->slot regime)))
    (when (or (and (fx>= slot 0) (fx<= slot 4)) (fx= slot 13))
      (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink slot 1)))
  (when (fx> tokens 0)
    (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 5 tokens))
  (when (fx> gpu-waves 0)
    (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 6 gpu-waves))
  (when (fx> dram-read 0)
    (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 7 dram-read))
  (when (fx> dram-saved 0)
    (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 8 dram-saved))
  (when (fx> sse-watermark 0)
    (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 9 sse-watermark))
  (when dred-abort?
    (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 10 1))
  (void))

(def (http-epistemic-cascade-distill-fault-count) => :fixnum
  (%read-cascade-slot 12))

(def (invoke-epistemic-distill-hook-accounted! (fn : :procedure) tag txt) => :void
  (with-catch
    (lambda (_e)
      (telemetry-sink-record-slot! default-http-epistemic-cascade-telemetry-sink 12 1)
      (void))
    (lambda ()
      (fn tag txt)
      (void))))

(def (http-epistemic-cascade-telemetry-snapshot) => :list
  (let* ((l0   (%read-cascade-slot 0))
         (fw   (%read-cascade-slot 1))
         (mc   (%read-cascade-slot 2))
         (dfa  (%read-cascade-slot 3))
         (kbp  (%read-cascade-slot 4))
         (toks (%read-cascade-slot 5))
         (wavs (%read-cascade-slot 6))
         (dr   (%read-cascade-slot 7))
         (ds   (%read-cascade-slot 8))
         (wm   (%read-cascade-slot 9))
         (ab   (%read-cascade-slot 10))
         (miss (%read-cascade-slot 11))
         (df   (%read-cascade-slot 12))
         (jc   (%read-cascade-slot 13))
         (tot  (fx+ l0 (fx+ fw (fx+ mc (fx+ dfa (fx+ kbp jc))))))
         (amp-x100 (fxquotient (fx* toks 100) (fxmax 1 wavs))))
    `((l0-exact-hits         . ,l0)
      (symbolic-full-hits    . ,fw)
      (mcone-hole-hits       . ,mc)
      (dfa-span-hits         . ,dfa)
      (progressive-kbp-hits  . ,kbp)
      (jepa-cluster-hits     . ,jc)
      (total-served          . ,tot)
      (tokens-emitted        . ,toks)
      (gpu-waves             . ,wavs)
      (amplification-x100    . ,amp-x100)
      (dram-bytes-read       . ,dr)
      (dram-bytes-saved      . ,ds)
      (sse-watermark-sum     . ,wm)
      (dred-aborts           . ,ab)
      (fallback-misses       . ,miss)
      (distill-hook-faults   . ,df))))

(def (http-epistemic-cascade-telemetry-hash)
  (let ((s (http-epistemic-cascade-telemetry-snapshot)))
    (hash ("l0_exact_hits"        (cdr (assq 'l0-exact-hits s)))
          ("symbolic_full_hits"   (cdr (assq 'symbolic-full-hits s)))
          ("mcone_hole_hits"      (cdr (assq 'mcone-hole-hits s)))
          ("dfa_span_hits"        (cdr (assq 'dfa-span-hits s)))
          ("progressive_kbp_hits" (cdr (assq 'progressive-kbp-hits s)))
          ("jepa_cluster_hits"    (cdr (assq 'jepa-cluster-hits s)))
          ("total_served"         (cdr (assq 'total-served s)))
          ("tokens_emitted"       (cdr (assq 'tokens-emitted s)))
          ("gpu_waves"            (cdr (assq 'gpu-waves s)))
          ("amplification_x100"   (cdr (assq 'amplification-x100 s)))
          ("dram_bytes_read"      (cdr (assq 'dram-bytes-read s)))
          ("dram_bytes_saved"     (cdr (assq 'dram-bytes-saved s)))
          ("sse_watermark_sum"    (cdr (assq 'sse-watermark-sum s)))
          ("dred_aborts"          (cdr (assq 'dred-aborts s)))
          ("fallback_misses"      (cdr (assq 'fallback-misses s)))
          ("distill_hook_faults"  (cdr (assq 'distill-hook-faults s))))))

;; ── 2. Direct OpenAI JSON, Zero-Hop SSE & Canonical Transcript Key Helpers ─

(def (make-cascade-sync-emitter-iface)
  (let-values (((em _raw) (make-sync-buffer-span-emitter-iface)))
    em))

(def (make-openai-completion-json-payload (req-id : :string)
                                          (model-name : :string)
                                          (is-chat? : :boolean)
                                          (text : :string)
                                          (finish-reason : :string := "stop"))
  (if is-chat?
    (hash ("id" req-id) ("object" "chat.completion") ("model" model-name)
          ("choices" (list (hash ("index" 0)
                                 ("message" (hash ("role" "assistant") ("content" text)))
                                 ("finish_reason" finish-reason)))))
    (hash ("id" req-id) ("object" "text_completion") ("model" model-name)
          ("choices" (list (hash ("index" 0)
                                 ("text" text)
                                 ("finish_reason" finish-reason)))))))

(def (estimate-cascade-tokens (text : :string)) => :fixnum
  (let ((n (string-length text)))
    (if (fx<= n 0) 0 (fxmax 1 (fxquotient (fx+ n 3) 4)))))

(def (emit-openai-direct-response! resp
                                   (is-chat? : :boolean)
                                   (stream? : :boolean)
                                   (req-id : :string)
                                   (model-name : :string)
                                   (text : :string)
                                   (make-sse-emitter-fn : :procedure)
                                   (watermark-fn : :procedure)
                                   (json-override #f)
                                   (begin-sse-fn : :procedure := begin-sse-stream!)
                                   (write-json-fn : :procedure := write-json-response!))
  (let ((est-toks (estimate-cascade-tokens text)))
    (if stream?
      (let ((writer (begin-sse-fn resp)))
        (let-values (((em-iface raw-em) (make-sse-emitter-fn writer 0)))
          (using (e em-iface :- SpanEmitterIface)
            (when (fx> (string-length text) 0)
              (e.emit-delta! req-id model-name is-chat? text))
            (e.emit-final! req-id model-name is-chat? "stop" #f #f)
            (e.emit-done!))
          (values est-toks (:- (watermark-fn raw-em) :fixnum))))
      (begin
        (write-json-fn
          resp OK
          (or json-override
              (make-openai-completion-json-payload req-id model-name is-chat? text "stop")))
        (values est-toks 0)))))

(def (%frame-seg (s : :string)) => :string
  (string-append (number->string (string-length s)) ":" s ";"))

;; Injective length-prefixed multi-turn + tenant-scoped canonical key extraction.
(def (extract-zero-gpu-canonical-prompt obj (is-chat? : :boolean))
  (cond
    ((not (hash-table? obj)) #f)
    ((or (json-get obj "fact_updates") (json-get obj "causal_context")
         (json-get obj "decision_request") (json-get obj "inference_program")
         (json-get obj "rlvr_rollout") (json-get obj "context_graph")) #f)
    (else
     (let* ((ten-raw (or (json-get obj "tenant_id") (json-get obj "user")))
            (tenant  (and (string? ten-raw) (fx> (string-length ten-raw) 0) ten-raw))
            (ten-pfx (if tenant (string-append "[T:" (%frame-seg tenant) "]") "")))
       (if is-chat?
         (let ((msgs (json-get obj "messages")))
           (if (not (and (list? msgs) (pair? msgs)))
             #f
             (if (and (not tenant)
                      (null? (cdr msgs))
                      (hash-table? (car msgs))
                      (let ((r (json-get (car msgs) "role"))
                            (c (json-get (car msgs) "content")))
                        (and (string? c) (fx> (string-length c) 0)
                             (or (not (string? r)) (string=? r "user")))))
               (json-get (car msgs) "content")
               (let lp ((xs msgs) (parts '()))
                 (if (null? xs)
                   (if (null? parts) #f (apply string-append (cons ten-pfx (reverse parts))))
                   (let* ((m (car xs))
                          (r (and (hash-table? m) (json-get m "role")))
                          (c (and (hash-table? m) (json-get m "content"))))
                     (if (not (and (string? r) (string? c)))
                       #f
                       (lp (cdr xs)
                           (cons (string-append "[M:" (%frame-seg r) (%frame-seg c) "]") parts)))))))))
         (let ((p (json-get obj "prompt")))
           (and (string? p) (fx> (string-length p) 0)
                (if tenant (string-append ten-pfx (%frame-seg p)) p))))))))
