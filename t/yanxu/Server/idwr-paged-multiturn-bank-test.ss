;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Verification Harness for `REQ-IDWR-81`
;;; (`230/230` CBMC Z3 Mutant Milestone / 28th Verified IDWR SysML v2 Package!):
;;;   1. Boots live co-resident `42.66 GiB` dual-model Pure Native EMMU Cache
;;;      gateway (`Qwen4-35B-A3B` 29.23 GiB H=2048 + `Gemma-4-26B-A4B` 13.43 GiB H=2816);
;;;   2. Executes 6 live HTTP/1.1 `POST /v1/chat/completions` turns using Gerbil
;;;      `:std/encoding/json` (`paged_bank: true`, `k_max: 2`):
;;;        - Turns 1..4 (`gemma-4-26b-a4b`, 4 distinct domains, >48 unique subwords):
;;;          spawns `total_clusters >= 3` while strictly enforcing
;;;          `peak_active_ram_clusters <= K_max = 2` by parking cold clusters
;;;          into Tier-3 Single-mmap PackStore (`cold_clusters_parked >= 1`);
;;;        - Turn 5 (`gemma-4-26b-a4b`, SSE `stream: true`, revisits evicted Domain A!):
;;;          triggers 128-bit Ghost-Resonance + 0-Syscall PackStore recall
;;;          (`revisit_recall_syscalls == 0`, `revisit_ghost_hamming == 0`),
;;;          evicts coldest hot cluster to maintain `<= K_max`, achieves
;;;          `revisit_ood_after == 0`, and unlocks `path == "endo-early-exit"`
;;;          (`revisit_early_exit == 1`, `data: [DONE]`);
;;;        - Turn 6 (`qwen4-35b-a3b`, live chat turn):
;;;          proves BOTH `42.66 GiB` models serve live in one OS process with
;;;          `0` reloads under Darwin CBF `< 512 MiB` phys RAM;
;;;   3. Verifies `GET /v1/mesh/emmu/paged-bank`, `GET /v1/8d/telemetry`, and
;;;      C11 Formal Contract `REQ-IDWR-81`!

(import :std/encoding/json
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/paged-multiturn-bank)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PACK  "/tmp/idwr_req81_paged_multiturn.kpack")
(def TEST-PORT  19494)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (%http-req port method path body-obj)
  (let* ((body (if body-obj (http-json-encode body-obj) ""))
         (c    (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
                            (if body-obj
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n" body)
             c)
    (force-output c)
    (let ((out (open-output-string)))
      (let lp ()
        (let ((ch (read-char c)))
          (unless (eof-object? ch) (write-char ch out) (lp))))
      (close-port c)
      (get-output-string out))))

(def (%extract-body raw)
  (let ((pos (http-str-find-sub raw "\r\n\r\n" 0)))
    (if pos (substring raw (+ pos 4) (string-length raw)) "")))

(def (%chat-req-obj model sess prompt stream? k-max)
  (list->hash-table
    `(("model"         . ,model)
      ("session_id"    . ,sess)
      ("tenant_domain" . 1001)
      ("max_tokens"    . 4)
      ("stream"        . ,stream?)
      ("paged_bank"    . #t)
      ("k_max"         . ,k-max)
      ("messages"      . ,(list (list->hash-table `(("role" . "user") ("content" . ,prompt))))))))

(def (%extract-sse-meta-obj sse-body)
  (let ((pos (http-str-find-sub sse-body "\"chatcmpl-meta\"" 0)))
    (if (not pos)
      (make-hash-table)
      (let* ((line-start (let lp ((i pos))
                           (if (or (<= i 0) (char=? (string-ref sse-body (- i 1)) #\newline))
                             i
                             (lp (- i 1)))))
             (json-start (if (and (<= (+ line-start 6) (string-length sse-body))
                                  (string=? (substring sse-body line-start (+ line-start 6)) "data: "))
                           (+ line-start 6)
                           line-start))
             (end        (or (http-str-find-sub sse-body "\n" json-start) (string-length sse-body)))
             (obj        (http-json-parse (substring sse-body json-start end)))
             (meta       (hash-get obj "x_idwr_8d_meta")))
        (if (hash-table? meta) meta (make-hash-table))))))

(def (run-req81-test!)
  (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                port: TEST-PORT wave: 24 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.15)
    (let* ((sess  "mesh-paged-multiturn-req81")
           (dom-a "Apple Silicon Metal unified Darwin memory bitplane cache allocator zero swap headroom telemetry kernel virtual page compression bandwidth")
           (dom-b "Byzantine Raft consensus CBMC Z3 SMT formal counterexample mutant verification theorem solver proof invariant model checker")
           (dom-c "Gerbil Scheme delimited continuation Merkle ledger compaction retraction algebraic effect handler runtime scheduler fiber trampoline")
           (dom-d "Quantum superconducting qubit Hamiltonian eigenstate adiabatic annealing entanglement decoherence error correction cryogenic microwave resonator")
           ;; Turns 1..4: 4 distinct domains on Gemma-4-26B with strict K_max = 2 RAM cap!
           (r1    (%http-req TEST-PORT "POST" "/v1/chat/completions" (%chat-req-obj "gemma-4-26b-a4b" sess dom-a #f 2)))
           (r2    (%http-req TEST-PORT "POST" "/v1/chat/completions" (%chat-req-obj "gemma-4-26b-a4b" sess dom-b #f 2)))
           (r3    (%http-req TEST-PORT "POST" "/v1/chat/completions" (%chat-req-obj "gemma-4-26b-a4b" sess dom-c #f 2)))
           (r4    (%http-req TEST-PORT "POST" "/v1/chat/completions" (%chat-req-obj "gemma-4-26b-a4b" sess dom-d #f 2)))
           ;; Turn 5: Revisit evicted Domain A via live SSE streaming!
           (r5    (%http-req TEST-PORT "POST" "/v1/chat/completions" (%chat-req-obj "gemma-4-26b-a4b" sess dom-a #t 2)))
           ;; Turn 6: Live Qwen4-35B turn in same process!
           (r6    (%http-req TEST-PORT "POST" "/v1/chat/completions" (%chat-req-obj "qwen4-35b-a3b" sess dom-b #f 2)))
           ;; Inspect paged-bank route + global telemetry
           (pb-raw  (%http-req TEST-PORT "GET" "/v1/mesh/emmu/paged-bank" #f))
           (tel-raw (%http-req TEST-PORT "GET" "/v1/8d/telemetry" #f))
           (all-200? (and (http-str-find-sub r1 "200 OK" 0)
                          (http-str-find-sub r2 "200 OK" 0)
                          (http-str-find-sub r3 "200 OK" 0)
                          (http-str-find-sub r4 "200 OK" 0)
                          (http-str-find-sub r5 "200 OK" 0)
                          (http-str-find-sub r5 "data: [DONE]" 0)
                          (http-str-find-sub r6 "200 OK" 0)
                          (http-str-find-sub pb-raw "200 OK" 0)
                          (http-str-find-sub tel-raw "200 OK" 0)))
           (m4     (or (hash-get (http-json-parse (%extract-body r4)) "x_idwr_8d_meta") (make-hash-table)))
           (m5     (%extract-sse-meta-obj (%extract-body r5)))
           (pbj    (http-json-parse (%extract-body pb-raw)))
           (tobj   (http-json-parse (%extract-body tel-raw)))
           (t      (mesh-gateway-telemetry-alist gw))
           (kcap   (http-json-extract-int pbj "k_max_cap" 0))
           (tot-c  (http-json-extract-int pbj "total_clusters_created" 0))
           (pk-act (http-json-extract-int pbj "peak_active_ram_clusters" 99))
           (uniq   (http-json-extract-int pbj "total_unique_subwords" 0))
           (parked (http-json-extract-int pbj "cold_clusters_parked" 0))
           (turns  (http-json-extract-int pbj "chat_turns_completed" 0))
           (rev-rc (http-json-extract-int m5 "paged_recalled" 0))
           (rev-sy (http-json-extract-int m5 "paged_recall_syscalls" 99))
           (rev-hm (http-json-extract-int m5 "paged_ghost_hamming" 128))
           (rev-od (http-json-extract-int m5 "ood_flagged" 99))
           (rev-pt (http-json-extract-str m5 "path" ""))
           (rev-ee (if (string=? rev-pt "endo-early-exit") 1 0))
           (dk-rd  (http-json-extract-int pbj "disk_gguf_reads" 99))
           (tel-tr (http-json-extract-int tobj "paged_bank_chat_turns" 0))
           (nat-j  (if (and all-200? (>= tel-tr 5)) 1 0))
           (phys   (%alist-ref t 'peak-phys-mb))
           (resm   (%alist-ref t 'last-resident-mb))
           (mtl    (%alist-ref t 'peak-mtl-mb))
           (hr     (%alist-ref t 'darwin-headroom-mb))
           (dm     (%alist-ref t 'distinct-models-served))
           (rel    (%alist-ref t 'model-reload-count))
           (aux    (%alist-ref t 'aux-router-ram-mb))
           (nan-t  (+ (%alist-ref t 'total-nan-inf) (%alist-ref t 'pm-nan-inf)))
           (adm?   (paged-multiturn-contract-admitted?
                     (%alist-ref t 'emmu-cache-native-only)
                     (%alist-ref t 'planes-disjoint)
                     kcap tot-c pk-act uniq parked turns
                     rev-rc rev-sy rev-hm rev-od rev-ee dk-rd nat-j
                     dm rel aux phys mtl hr nan-t)))
      (display (string-append
                 "PAGED-MULTITURN | turns=" (number->string turns)
                 " | k_max=" (number->string kcap)
                 " | total_clusters=" (number->string tot-c)
                 " | peak_active_ram=" (number->string pk-act)
                 " | unique_subwords=" (number->string uniq)
                 " | cold_parked=" (number->string parked)
                 " | t4_active=" (number->string (http-json-extract-int m4 "paged_active_clusters" 0))
                 " | t5_recalled=" (number->string rev-rc)
                 " | t5_recall_sys=" (number->string rev-sy)
                 " | t5_hamming=" (number->string rev-hm)
                 " | t5_ood=" (number->string rev-od)
                 " | t5_path=" rev-pt
                 " | disk_reads=" (number->string dk-rd) "\n"))
      (display (string-append
                 "MEM-4METRIC-42G | peak_phys=" (number->string phys) "MiB"
                 " | resident=" (number->string resm) "MiB"
                 " | peak_mtl=" (number->string mtl) "MiB"
                 " | darwin_headroom=" (number->string hr) "MiB"
                 " | distinct_models=" (number->string dm)
                 " | reloads=" (number->string rel)
                 " | aux_ram=" (number->string aux) "MiB"
                 " | nan=" (number->string nan-t) "\n"))
      (display (string-append
                 "HARNESS-OK | req81=" (if adm? "#t" "#f")
                 " | emmu_cache_native_only=" (number->string (%alist-ref t 'emmu-cache-native-only))
                 " | peak_ram_clusters=" (number->string pk-act) "/" (number->string kcap)
                 " | total_clusters=" (number->string tot-c)
                 " | uniq=" (number->string uniq)
                 " | recall_sys=" (number->string rev-sy)
                 " | revisit_path=" rev-pt
                 " | nan=" (number->string nan-t) "\n"))
      (close-mesh-gateway! gw)
      (unless adm? (error "REQ-IDWR-81 paged multi-turn chat bank contract failed")))))

(run-req81-test!)
