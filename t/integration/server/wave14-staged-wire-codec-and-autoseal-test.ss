;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-14 True-SMP Verification Suite (ADR-0200):
;;;   1. Staged `:std/encoding/json` OpenAI JSON/SSE Wire Codec round-trip parity
;;;      (Chat + Text, RFC-8259 escapes, multi-byte UTF-8, fail-closed bounds).
;;;   2. Zero-alloc single-return `evaluate-epistemic-http-short-circuit-into!`
;;;      + `sp.tx-ring` enqueue + 8-thread True-SMP concurrency stress (`0` misses).
;;;   3. Live L2 completion callback (`make-epistemic-l2-distill-callback`) ->
;;;      `k >= 3` upward distillation -> automatic PackStore auto-seal cadence ->
;;;      cold-restart warm hydration across a brand-new bridge.
;;;   4. Coupled `Runtime.config` POO hot-reload + Ceiling XXX `TurnConfigFence`
;;;      synchronization and rollback.

(import :std/test
        :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-wire-codec
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge)

(export wave14-staged-wire-codec-and-autoseal-test)

(def (%mk-tmp-dir tag)
  (let ((d (string-append "/tmp/kont-w14-" tag "-"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))))
    (create-directory* d)
    d))

(def %test-json-opts (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))

(def (%u8->json (v : :u8vector))
  (u8vector->json v %test-json-opts))

(def (%str->json (s : :string))
  (string->json s %test-json-opts))

(def (%u8-prefix->json (buf : :u8vector) (len : :fixnum))
  (let ((sl (make-u8vector len 0)))
    (subu8vector-move! buf 0 len sl 0)
    (%u8->json sl)))

(def (%split-sse-frames (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
        ((fx>= (fx+ i 1) n)
         (let ((tail (if (fx< start n) (cons (substring s start n) acc) acc)))
           (reverse (filter (lambda (x) (fx> (string-length x) 0)) tail))))
        ((and (char=? (string-ref s i) #\newline)
              (char=? (string-ref s (fx+ i 1)) #\newline))
         (lp (fx+ i 2) (fx+ i 2) (cons (substring s start i) acc)))
        (else (lp (fx+ i 1) start acc))))))

(def (%has-prefix? (s : :string) (pfx : :string))
  (let ((pl (string-length pfx)))
    (and (fx>= (string-length s) pl)
         (string=? (substring s 0 pl) pfx))))

(def wave14-staged-wire-codec-and-autoseal-test
  (test-suite "Wave-14 Staged :std/encoding/json Wire Codec & Auto-Seal Distillation (ADR-0200)"

    (test-case "Pillar A: Staged JSON/SSE codec matches :std/encoding/json parity (ASCII, escapes, UTF-8, bounds)"
      (let* ((tricky-ans (string-append "Line1 \"quoted\" \\path\\\nLine2\tTab"
                                        (string (integer->char 7))
                                        " 中文🚀Ω"))
             (created-s  1765200000)
             (meta       '((slot . 7) (graduated . #t) (dram-bytes-avoided . 20000000)
                           (world-epoch . 3) (slab-generation . 5)))
             (ref-chat   (%u8->json
                           (json->u8vector
                             (build-epistemic-short-circuit-openai-payload
                               "req-w14-1" "qwen3-test" #t tricky-ans meta))))
             (wal-chat   (%u8->json
                           (json->u8vector
                             (build-epistemic-short-circuit-openai-walist
                               "req-w14-1" "qwen3-test" #t tricky-ans created-s 20000000 7 #t 3 5))))
             (u8-chat    (encode-epistemic-short-circuit-json-u8
                           "req-w14-1" "qwen3-test" #t tricky-ans created-s 20000000 7 #t 3 5))
             (parsed-ch  (%u8->json u8-chat))
             (scratch    (make-epistemic-wire-scratch-u8 2048))
             (n-written  (encode-epistemic-short-circuit-json-into!
                           scratch 0 "req-w14-1" "qwen3-test" #t tricky-ans created-s 20000000 7 #t 3 5))
             (parsed-in  (%u8-prefix->json scratch n-written))
             (tiny-buf   (make-u8vector 16 0)))
        ;; Exact byte-count match & fail-closed buffer bounds.
        (check (fx= n-written (u8vector-length u8-chat)) => #t)
        (check (encode-epistemic-short-circuit-json-into!
                 tiny-buf 0 "req-w14-1" "qwen3-test" #t tricky-ans created-s 20000000 7 #t 3 5)
               => -1)
        ;; Chat JSON field-for-field equivalence with `:std/encoding/json` reference.
        (check (json-get parsed-ch "id") => (json-get ref-chat "id"))
        (check (json-get parsed-ch "object") => "chat.completion")
        (check (json-get parsed-ch "created") => created-s)
        (check (json-get parsed-ch "model") => "qwen3-test")
        (check (json-get (json-get (car (json-get parsed-ch "choices")) "message") "content")
               => tricky-ans)
        (check (json-get (json-get (car (json-get parsed-in "choices")) "message") "content")
               => tricky-ans)
        (check (json-get (json-get (car (json-get wal-chat "choices")) "message") "content")
               => tricky-ans)
        (check (json-get (json-get parsed-ch "kontinuum") "tlb_slot") => 7)
        (check (json-get (json-get parsed-ch "kontinuum") "graduated") => #t)
        (check (json-get (json-get parsed-ch "kontinuum") "world_epoch") => 3)
        (check (json-get (json-get parsed-ch "kontinuum") "slab_generation") => 5)
        ;; Text completion JSON + 3-frame Chat & Text SSE parity.
        (let* ((u8-txt   (encode-epistemic-short-circuit-json-u8
                           "req-w14-2" "qwen3-test" #f tricky-ans created-s 20000000 2 #f 4 6))
               (p-txt    (%u8->json u8-txt))
               (sse-ch   (utf8->string
                           (encode-epistemic-short-circuit-sse-u8
                             "req-w14-3" "qwen3-test" #t tricky-ans created-s 20000000 7 #t 3 5)))
               (frames   (%split-sse-frames sse-ch)))
          (check (json-get p-txt "object") => "text_completion")
          (check (json-get (car (json-get p-txt "choices")) "text") => tricky-ans)
          (check (json-get (json-get p-txt "kontinuum") "graduated") => #f)
          (check (length frames) => 3)
          (check (%has-prefix? (car frames) "data: ") => #t)
          (check (%has-prefix? (cadr frames) "data: ") => #t)
          (check (caddr frames) => "data: [DONE]")
          (let ((f1 (%str->json (substring (car frames) 6 (string-length (car frames)))))
                (f2 (%str->json (substring (cadr frames) 6 (string-length (cadr frames))))))
            (check (json-get (json-get (car (json-get f1 "choices")) "delta") "content") => tricky-ans)
            (check (json-get (car (json-get f2 "choices")) "finish_reason") => "stop")
            (check (json-get (json-get f2 "kontinuum") "slab_generation") => 5)))))

    (test-case "Pillar A: 8-thread True-SMP zero-alloc wire-into! + tx-ring stress (0 misses, exact hits)"
      (let* ((dir    (%mk-tmp-dir "smp8"))
             (br     (post-bandwidth-live-bridge-create 64 28000 #f dir "w14-m" "w14-g" "w14-a"))
             (prompt "Compute deterministic SLA verdict for host-m2")
             (phash  (epistemic-string-hash-unboxed prompt))
             (ans    "{\"status\":\"ok\",\"latency_ns\":650}"))
        (post-bandwidth-boot-serving-plane! br 1)
        (let ((slot (post-bandwidth-install-short-circuit! br phash 0 1 (lambda (_c) ans) 9101 9101))
              (slab (epistemic-serving-plane-slab (post-bandwidth-live-bridge-serving-plane br))))
          (let lp ((i 0))
            (when (fx< i 3)
              (gambit-emmu-slab-record-clean-hit! slab slot)
              (lp (fx+ i 1)))))
        (let* ((n-threads 8)
               (iters     2000)
               (ok-box    (make-atomic-fxbox 0))
               (err-box   (make-atomic-fxbox 0))
               (ths
                (let lp ((t 0) (acc '()))
                  (if (fx>= t n-threads)
                    acc
                    (lp (fx+ t 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let ((buf (make-epistemic-wire-scratch-u8 2048)))
                                (let run ((i 0))
                                  (when (fx< i iters)
                                    (let ((n (evaluate-epistemic-http-short-circuit-into!
                                               br buf "req-smp" "w14-m" #t #f prompt #f
                                               0.0 1 #f 1765200000 #f (fx= i 0))))
                                      (if (fx> n 0)
                                        (begin
                                          (when (fx= i 0)
                                            (let ((p (%u8-prefix->json buf n)))
                                              (unless (string=? (json-get (json-get (car (json-get p "choices")) "message") "content") ans)
                                                (atomic-fxbox-fetch-add! err-box 1 (memory-order relaxed)))))
                                          (atomic-fxbox-fetch-add! ok-box 1 (memory-order relaxed)))
                                        (atomic-fxbox-fetch-add! err-box 1 (memory-order relaxed))))
                                    (run (fx+ i 1)))))))
                          acc))))))
          (for-each thread-join! ths)
          (let ((m (post-bandwidth-live-metrics-payload br)))
            (check (atomic-fxbox-ref ok-box (memory-order acquire)) => (fx* n-threads iters))
            (check (atomic-fxbox-ref err-box (memory-order acquire)) => 0)
            (check (json-get m "http_short_circuit_hits") => (fx* n-threads iters))
            (check (json-get m "http_short_circuit_misses") => 0)
            (check (json-get m "l3_gpu_fallbacks") => 0)))))

    (test-case "Pillar B: Live L2 callback -> k>=3 distillation -> PackStore auto-seal -> cold-restart hydration"
      (let* ((dir (%mk-tmp-dir "autoseal"))
             (br  (post-bandwidth-live-bridge-create 64 28000 #f dir "w14-m" "w14-g" "w14-a"))
             (p1  "Explain deterministic theorem Alpha")
             (p2  "Explain deterministic theorem Beta"))
        (post-bandwidth-boot-serving-plane! br 1)
        (check (post-bandwidth-set-auto-seal-every! br 2) => 2)
        ;; Stochastic (temp > 0) returns `#f` callback; SpecComplete returns callback.
        (check (make-epistemic-l2-distill-callback p1 #f 0.7 1 #f #f br) => #f)
        (let ((cb1 (make-epistemic-l2-distill-callback p1 #f 0.0 1 #f #f br))
              (cb2 (make-epistemic-l2-distill-callback p2 #f 0.0 1 #f #f br)))
          (check (procedure? cb1) => #t)
          ;; Non-stop / tool-call completions must be ignored safely.
          (cb1 'length "partial-cut" #f)
          (cb1 'stop "tool-json" '(("id" . "tc1")))
          (check (json-get (post-bandwidth-live-metrics-payload br) "l2_auto_promotions") => 0)
          ;; 3 clean deterministic completions on p1 -> promote #1 (auto-seal waits for #2).
          (cb1 'stop "Theorem Alpha verified." #f)
          (cb1 'stop "Theorem Alpha verified." #f)
          (cb1 'stop "Theorem Alpha verified." #f)
          (let ((m1 (post-bandwidth-live-metrics-payload br)))
            (check (json-get m1 "l2_auto_promotions") => 1)
            (check (json-get m1 "probation_auto_seals") => 0))
          ;; Immediate L0 wire hit on p1!
          (let-values (((hit? st wire _sl _wep _gen)
                        (evaluate-epistemic-http-short-circuit-u8
                          br "r-p1" "w14-m" #t #f p1 #f 0.0 1 #f #f 1765200001)))
            (check hit? => #t)
            (check st => 'l0-short-circuit)
            (check (json-get (json-get (car (json-get (%u8->json wire) "choices")) "message") "content")
                   => "Theorem Alpha verified."))
          ;; 3 clean completions on p2 -> promote #2 -> auto-seal fires automatically!
          (cb2 'stop "Theorem Beta verified." #f)
          (cb2 'stop "Theorem Beta verified." #f)
          (cb2 'stop "Theorem Beta verified." #f)
          (let ((m2 (post-bandwidth-live-metrics-payload br)))
            (check (json-get m2 "l2_auto_promotions") => 2)
            (check (json-get m2 "probation_auto_seals") => 1)
            (check (fx>= (json-get m2 "slab_commits") 1) => #t)
            (check (fx>= (json-get m2 "epistemic_slab_generation") 1) => #t)))
        ;; Cold restart: brand-new bridge pointed at the same `dir` warm-hydrates `gen >= 1`!
        (let* ((sealed-ep (.@ (epistemic-serving-plane-metrics (post-bandwidth-live-bridge-serving-plane br)) epoch))
               (resolver  (lambda (_rid _gid) (lambda (_ctx) "HYDRATED_FROM_AUTOSEAL")))
               (br-cold   (post-bandwidth-live-bridge-create 64 28000 #f dir "w14-m" "w14-g" "w14-a")))
          (post-bandwidth-boot-serving-plane! br-cold sealed-ep resolver)
          (let ((h (post-bandwidth-health-summary br-cold)))
            (check (json-get h "boot_barrier_online") => #t)
            (check (fx>= (json-get h "slab_generation") 1) => #t)))))

    (test-case "Pillar C: Runtime.config POO hot-reload couples cleanly to Ceiling XXX TurnConfigFence"
      (let* ((dir  (%mk-tmp-dir "cfg"))
             (br   (post-bandwidth-live-bridge-create 64 28000 #f dir "w14-m" "w14-g" "w14-a"))
             (rt   (make-dynamic-config-runtime))
             (gen0 (json-get (post-bandwidth-live-metrics-payload br) "config_live_gen")))
        (post-bandwidth-boot-serving-plane! br 1)
        (check (post-bandwidth-attach-dynamic-config! br rt) => #t)
        ;; Disable fact projection live -> disables short-circuit AND advances TurnConfigFence.
        (dynamic-config-reload-json! rt 'serving
          (json->string (hash ("fact-projection-mode" "disabled")
                              ("bandwidth-cap-pct" 50))))
        (check (post-bandwidth-sync-dynamic-config! br) => #t)
        (let ((m1 (post-bandwidth-live-metrics-payload br)))
          (check (json-get m1 "short_circuit_enabled") => #f)
          (check (json-get m1 "config_fence_safe") => #t)
          (check (fx> (json-get m1 "config_live_gen") gen0) => #t))
        ;; Rollback -> restores short-circuit AND advances TurnConfigFence cleanly.
        (dynamic-config-rollback! rt 'serving)
        (check (post-bandwidth-sync-dynamic-config! br) => #t)
        (let ((m2 (post-bandwidth-live-metrics-payload br)))
          (check (json-get m2 "short_circuit_enabled") => #t)
          (check (json-get m2 "config_fence_safe") => #t))))))
