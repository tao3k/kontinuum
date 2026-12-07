;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme + Native Metadata Unit Tests for ADR-0021 Stage 21C:
;;;   - Path-rename-invariant model identity (`resolve-model-identity`,
;;;     `c-kont-model-name`, Quint #29 `invPathRenameInvariantIdentity`, Lean Thm 103)
;;;   - Zero-hardcoding typed `chat-dialect` registry (`resolve-chat-dialect`,
;;;     `register-chat-dialect!`, `format-chat-prompt`, Quint #29 `invZeroHardcodedDialectBranch`)

(import :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/scheduler-plane/serve-types)

(export model-dialect-test)

(def (%remove-if-exists! (path : :string))
  (when (file-exists? path)
    (with-catch void (lambda () (delete-file path)))))

(def (%cleanup-dir! (dir : :string))
  (when (file-exists? dir)
    (for-each (lambda (f) (%remove-if-exists! (string-append dir "/" f)))
              '("config.json" "model.safetensors" "tokenizer.json" "kontinuum_q4_0.bin"))
    (with-catch void (lambda () (delete-directory dir)))))

(def model-dialect-test
  (test-suite "ADR-0021 Stage 21C metadata-driven model identity & typed chat-dialect registry"
    (test-case "Path-rename-invariant model identity ignores decoy directory & filename substrings (Lean Thm 103)"
      (let* ((tag (number->string (inexact->exact (floor (* (now-s) 1000.0)))))
             (q3-a (string-append "/tmp/kont-unit-decoy-Llama-3-8B-" tag))
             (q3-b (string-append "/tmp/kont-unit-neutral-a-" tag))
             (l3-a (string-append "/tmp/kont-unit-decoy-Qwen3-3B-" tag ".gguf"))
             (l3-b (string-append "/tmp/kont-unit-neutral-b-" tag ".gguf")))
        (try
          (begin
            ;; 1. Safetensors fixture: decoy path containing "Llama-3-8B" MUST still resolve to Qwen3 metadata!
            (check (c-kont-emit-multiarch-e2e-fixture "qwen3" q3-a 0) => 1)
            (check (c-kont-emit-multiarch-e2e-fixture "qwen3" q3-b 0) => 1)
            (let ((m1 (c-kont-model-load q3-a "safetensors" "f16" 16))
                  (m2 (c-kont-model-load q3-b "safetensors" "f16" 16)))
              (try
                (begin
                  (check (resolve-model-identity m1) => "Qwen/Qwen3-2L-256d")
                  (check (resolve-model-identity m2) => "Qwen/Qwen3-2L-256d")
                  (check (resolve-model-identity m1) => (resolve-model-identity m2))
                  (check (c-kont-model-arch-name m1) => "qwen3")
                  ;; Explicit override takes precedence cleanly over metadata
                  (check (resolve-model-identity m1 "custom/override-id") => "custom/override-id")
                  ;; Missing model fails cleanly to "unknown-model"
                  (check (resolve-model-identity #f) => "unknown-model"))
                (finally
                  (when m1 (c-kont-model-destroy m1))
                  (when m2 (c-kont-model-destroy m2)))))

            ;; 2. GGUF v3 fixture: decoy filename containing "Qwen3-3B" MUST still resolve to Llama-3 general.name!
            (check (c-kont-emit-multiarch-e2e-fixture "llama" l3-a 1) => 1)
            (check (c-kont-emit-multiarch-e2e-fixture "llama" l3-b 1) => 1)
            (let ((g1 (c-kont-model-load l3-a "gguf" "auto" 16))
                  (g2 (c-kont-model-load l3-b "gguf" "auto" 16)))
              (try
                (begin
                  (check (resolve-model-identity g1) => "meta-llama/Llama-3-2L-256d")
                  (check (resolve-model-identity g2) => "meta-llama/Llama-3-2L-256d")
                  (check (resolve-model-identity g1) => (resolve-model-identity g2))
                  (check (c-kont-model-arch-name g1) => "llama"))
                (finally
                  (when g1 (c-kont-model-destroy g1))
                  (when g2 (c-kont-model-destroy g2))))))
          (finally
            (%cleanup-dir! q3-a)
            (%cleanup-dir! q3-b)
            (%remove-if-exists! l3-a)
            (%remove-if-exists! l3-b)))))

    (test-case "Data-driven typed chat-dialect registry formats ChatML, Llama-3 & custom dialects with zero hardcoded branches"
      (check (chat-dialect-name (resolve-chat-dialect "qwen2")) => "chatml")
      (check (chat-dialect-name (resolve-chat-dialect "qwen3")) => "chatml")
      (check (chat-dialect-name (resolve-chat-dialect "deepseek2")) => "chatml")
      (check (chat-dialect-name (resolve-chat-dialect "llama")) => "llama3")
      (check (chat-dialect-name (resolve-chat-dialect "llama3")) => "llama3")
      (check (chat-dialect-name (resolve-chat-dialect "unregistered-arch")) => "chatml")

      (let ((msgs (list (hash ("role" "developer") ("content" "Rule 1."))
                        (hash ("role" "user") ("content" "Ping"))
                        (hash ("role" "tool") ("content" "{\"ok\":true}")))))
        (let ((p-qwen  (format-chat-prompt msgs #f "qwen3"))
              (p-llama (format-chat-prompt msgs #f "llama")))
          (check (string-prefix? p-qwen "<|im_start|>system\nRule 1.<|im_end|>\n") => #t)
          (check (string-contains? p-qwen "<|im_start|>user\n<tool_response>\n{\"ok\":true}\n</tool_response><|im_end|>\n") => #t)
          (check (string-suffix? p-qwen "<|im_start|>assistant\n") => #t)

          (check (string-prefix? p-llama "<|begin_of_text|><|start_header_id|>system<|end_header_id|>\n\nRule 1.<|eot_id|>") => #t)
          (check (string-contains? p-llama "<|start_header_id|>ipython<|end_header_id|>\n\n<tool_response>\n{\"ok\":true}\n</tool_response><|eot_id|>") => #t)
          (check (string-suffix? p-llama "<|start_header_id|>assistant<|end_header_id|>\n\n") => #t))

        ;; Runtime extensibility: register a new dialect without touching `format-chat-prompt`!
        (register-chat-dialect!
          "custom-turn-test"
          (make-chat-dialect "custom-turn-test" "<bos>" "<start>" "\n" "<end>\n" "tool_out" "[TR]" "[/TR]"))
        (let ((p-custom (format-chat-prompt msgs #f "custom-turn-test")))
          (check (string-prefix? p-custom "<bos><start>system\nRule 1.<end>\n") => #t)
          (check (string-contains? p-custom "<start>tool_out\n[TR]{\"ok\":true}[/TR]<end>\n") => #t)
          (check (string-suffix? p-custom "<start>assistant\n") => #t)))

      ;; Qwen3.5 / Bonsai dialect suffix + lossless RFC-3629 CJK/emoji UTF-8 streaming decoder.
      (check (chat-dialect-name (resolve-chat-dialect "qwen35")) => "qwen35")
      (let ((p-q35 (format-chat-prompt (list (hash ("role" "user") ("content" "你好"))) #f "qwen35")))
        (check (string-suffix? p-q35 "<|im_start|>assistant\n<think>\n\n</think>\n\n") => #t))
      ;; Split 3-byte rare Hanzi `龘` (E9 BE 98) and 4-byte emoji `🚀` (F0 9F 9A 80)
      (let ((u-split3 (u8vector #xE4 #xBD #xA0 #xE9 #xBE))
            (u-full3  (u8vector #xE4 #xBD #xA0 #xE9 #xBE #x98))
            (u-split4 (u8vector #xF0 #x9F #x9A))
            (u-full4  (u8vector #xF0 #x9F #x9A #x80)))
        (check (c-kont-utf8-complete-prefix-len u-split3 5) => 3)
        (check (c-kont-utf8-decode-slice u-split3 0 3) => "你")
        (check (c-kont-utf8-complete-prefix-len u-full3 6) => 6)
        (check (c-kont-utf8-decode-slice u-full3 0 6) => "你龘")
        (check (c-kont-utf8-complete-prefix-len u-split4 3) => 0)
        (check (c-kont-utf8-complete-prefix-len u-full4 4) => 4)
        (check (c-kont-utf8-decode-slice u-full4 0 4) => "🚀")))))
