;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Serving Adapter for Coding Agent C4 Compaction Shield & AOT Tier-3
;;; KV-Cartridges (`server/wire/agent-context-shield.ss`).
;;;   Bridges `:tao3k/kontinuum/compiler/stratum-graph-kv/agent-shield` into
;;;   `kontinuum-serve`'s sealed `/v1/chat/completions` pipeline:
;;;     - Canonicalizes OpenAI `tools` order prior to Byte-DFA compilation
;;;     - Compiles standard `messages` + `tools` into 4-stratum C4 prompts
;;;       and `c4-receipt` envelopes feeding Global Spine COW sharing,
;;;       Single-Flight prefill deduplication, and Tier-3 Disk KV-Cartridges
;;;     - Tracks atomic telemetry exposed on `GET /metrics`
;;;   Typed AOT hot-path module, strictly zero `Any` / `:t` types.

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-dispatch-default-governor
                 substrate-dispatch-cartridge-pin-admissible?
                 substrate-dispatch-shield-ttl-ms)
        :tao3k/kontinuum/compiler/stratum-graph-kv/agent-shield
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard)

(export agent-shield-env-default?
        agent-shield-enabled-for-request?
        prepare-agent-shield-tools-obj
        compile-agent-shield-request!
        agent-shield-metrics
        reset-agent-shield-metrics!)

(def %shield-requests-total     (make-atomic-fxbox 0))
(def %shield-volatile-relocated (make-atomic-fxbox 0))
(def %shield-late-sys-relocated (make-atomic-fxbox 0))
(def %shield-tools-reordered    (make-atomic-fxbox 0))
(def %shield-compactions        (make-atomic-fxbox 0))
(def %shield-cartridge-pins     (make-atomic-fxbox 0))
(def %shield-pin-demotions      (make-atomic-fxbox 0))
(def %shield-ttl-clamps         (make-atomic-fxbox 0))

(def (reset-agent-shield-metrics!)
  => :void
  (atomic-fxbox-set! %shield-requests-total 0 (memory-order release))
  (atomic-fxbox-set! %shield-volatile-relocated 0 (memory-order release))
  (atomic-fxbox-set! %shield-late-sys-relocated 0 (memory-order release))
  (atomic-fxbox-set! %shield-tools-reordered 0 (memory-order release))
  (atomic-fxbox-set! %shield-compactions 0 (memory-order release))
  (atomic-fxbox-set! %shield-cartridge-pins 0 (memory-order release))
  (atomic-fxbox-set! %shield-pin-demotions 0 (memory-order release))
  (atomic-fxbox-set! %shield-ttl-clamps 0 (memory-order release))
  (void))

(def (agent-shield-metrics)
  (hash ("requests_shielded" (atomic-fxbox-ref %shield-requests-total (memory-order acquire)))
        ("volatile_blocks_relocated" (atomic-fxbox-ref %shield-volatile-relocated (memory-order acquire)))
        ("late_system_msgs_relocated" (atomic-fxbox-ref %shield-late-sys-relocated (memory-order acquire)))
        ("tool_lists_canonicalized" (atomic-fxbox-ref %shield-tools-reordered (memory-order acquire)))
        ("compactions_shielded" (atomic-fxbox-ref %shield-compactions (memory-order acquire)))
        ("cartridge_pin_requests" (atomic-fxbox-ref %shield-cartridge-pins (memory-order acquire)))
        ("cartridge_pin_demotions" (atomic-fxbox-ref %shield-pin-demotions (memory-order acquire)))
        ("ttl_pressure_clamps" (atomic-fxbox-ref %shield-ttl-clamps (memory-order acquire)))))

(def *agent-shield-default-enabled* (make-parameter #f))

(def (agent-shield-env-default?)
  => :boolean
  (if (*agent-shield-default-enabled*) #t #f))

(def (agent-shield-enabled-for-request? obj (is-chat? : :boolean))
  => :boolean
  (and is-chat?
       (hash-table? obj)
       (list? (json-get obj "messages"))
       (not (hash-table? (json-get obj "context_graph")))
       (agent-shield-active-for-obj? obj (agent-shield-env-default?))))

;; Canonicalize `tools` list order BEFORE `parse-dfa-and-tools-for-request` when
;; C4 Agent Shield is active and `sort_tools` is enabled (default `#t`).
;; Returns `(values eff-obj reordered?)` without mutating the caller's hash table.
(def (prepare-agent-shield-tools-obj obj (is-chat? : :boolean))
  (if (not (and (agent-shield-enabled-for-request? obj is-chat?)
                (agent-shield-option-bool obj "sort_tools" #t)))
    (values obj #f)
    (let ((tools-raw (json-get obj "tools")))
      (if (not (and (list? tools-raw) (pair? tools-raw) (pair? (cdr tools-raw))))
        (values obj #f)
        (let-values (((sorted reordered?) (agent-shield-canonicalize-tools tools-raw)))
          (if (not reordered?)
            (values obj #f)
            (let ((cloned (make-hash-table)))
              (hash-for-each (lambda (k v) (hash-put! cloned k v)) obj)
              (hash-put! cloned "tools" sorted)
              (values cloned #t))))))))

;; Compile a shielded `/v1/chat/completions` request into a 4-stratum C4 prompt
;; and `c4-receipt`, updating live atomic telemetry.
;; Returns `(values prompt-str c4-receipt eff-ttl-ms)`.
(def (compile-agent-shield-request! obj
                                    (msgs : :list)
                                    (tools-block :? :string)
                                    (arch-name : :string)
                                    (scope : kv-scope)
                                    (reordered-tools? : :boolean)
                                    (req-ttl-ms :? :fixnum))
  (let* ((d (resolve-chat-dialect arch-name))
         (relocate-vol? (agent-shield-option-bool obj "relocate_volatile" #t))
         (preserve-comp? (agent-shield-option-bool obj "preserve_compaction" #t))
         (cart-obj (json-get obj "kv_cartridge"))
         (cart-id (and (hash-table? cart-obj)
                       (let ((cid (json-get cart-obj "id")))
                         (and (string? cid) (fx> (string-length cid) 0) cid))))
         (cart-pin? (and (hash-table? cart-obj)
                         (let ((p (json-get cart-obj "pin")))
                           (if (boolean? p) p #t))))
         (cart-ttl (and (hash-table? cart-obj)
                        (let ((t (json-get cart-obj "ttl_ms")))
                          (and (integer? t) (exact? t) (> t 0) t))))
         (scope-key (kv-scope-composite-scope-key scope)))
    ;; Pressure-adaptive bounded shield TTL & automatic cartridge-pin demotion!
    (let-values (((rwg-adm? rwg-plvl _rwg-vs) (residency-wave-guard-live-horizon-state)))
      (let* ((eff-pin? (and cart-pin?
                            (substrate-dispatch-cartridge-pin-admissible? rwg-adm? rwg-plvl)))
             (eff-ttl  (substrate-dispatch-shield-ttl-ms req-ttl-ms cart-ttl eff-pin? rwg-adm? rwg-plvl))
             (raw-req  (or req-ttl-ms cart-ttl)))
        (when (and cart-pin? (not eff-pin?))
          (atomic-fxbox-fetch-add! %shield-pin-demotions 1 (memory-order relaxed))
          (.call (substrate-dispatch-default-governor) record-shield-pin-demotion!))
        (when (and (integer? raw-req) (> raw-req eff-ttl))
          (atomic-fxbox-fetch-add! %shield-ttl-clamps 1 (memory-order relaxed))
          (.call (substrate-dispatch-default-governor) record-shield-ttl-clamp!))
        (using (dl d :- chat-dialect)
          (let-values (((prompt-str rcpt plan)
                        (agent-shield-compile-chat
                          msgs tools-block scope-key reordered-tools?
                          relocate-vol? preserve-comp? cart-id eff-pin?
                          dl.bos dl.role-prefix dl.role-suffix dl.turn-end
                          dl.tool-role dl.tool-resp-open dl.tool-resp-close)))
            (using (pl plan :- shield-plan)
              (atomic-fxbox-fetch-add! %shield-requests-total 1 (memory-order relaxed))
              (when (fx> pl.relocated-volatile-count 0)
                (atomic-fxbox-fetch-add! %shield-volatile-relocated pl.relocated-volatile-count (memory-order relaxed)))
              (when (fx> pl.relocated-late-sys-count 0)
                (atomic-fxbox-fetch-add! %shield-late-sys-relocated pl.relocated-late-sys-count (memory-order relaxed)))
              (when reordered-tools?
                (atomic-fxbox-fetch-add! %shield-tools-reordered 1 (memory-order relaxed)))
              (when pl.compaction-detected?
                (atomic-fxbox-fetch-add! %shield-compactions 1 (memory-order relaxed)))
              (when eff-pin?
                (atomic-fxbox-fetch-add! %shield-cartridge-pins 1 (memory-order relaxed))))
            (values prompt-str rcpt eff-ttl)))))))
