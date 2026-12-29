;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 101 (ADR-0172, REQ-JPROTO-76..80) Live Integration & Red-Team Suite:
;;;   1. Compiler-safe zero-alloc substring scanner (`rc-string-contains-at`,
;;;      `rc-string-contains?`) AND live verification that `extract-openai-tool-calls`
;;;      in `compiler/contract-decoder/tool-call-compiler.ss` extracts `<tool_call>`
;;;      blocks under `optimize: #t` (closing `builtin.ssxi.ss:1465` DCE bug).
;;;   2. Anchored HTTP/1.1 request-line matcher (`rc-http-request-line-match?`) and
;;;      anchored query string extractor (`rc-query-string`) blocking suffix hijacks,
;;;      query-smuggled routes, and sibling-prefix query hijacks (`?not_session_id=`).
;;;   3. Fail-closed `server/http-plane/features/microkernel-gateway/proof-audit.ss` (`POST /v1/timelines/dirty-cone`)
;;;      and `server/http-plane/features/microkernel-gateway/incremental-witness.ss` (`POST /v1/timelines/diff-snapshots`)
;;;      rejecting `domain_tag: false` (tenant-filter bypass), `domain_tag: 101.0` flonum,
;;;      and non-string `left_path` / `right_path` with HTTP 400.
;;;   4. Pre-admission fail-closed strict JSON (`http-parse-json-strict`), strict bool,
;;;      and exact-int checks across `server/http-plane/features/delimited-gateway/http-{agent,session,proof}-routes.ss`
;;;      without touching big-MoE admission (`with-admission!` invocation count stays 0!).
;;;   5. Source-level audit invariants: zero bare `(string-contains ...)` across
;;;      `compiler/`, `profiles/`, `runtime/`, `server/`, zero unanchored `http-str-contains?`
;;;      route checks in `http-sse.ss`, `build.ss <= 60 LOC`, all server/residency `< 800L`.

(import :std/test
        :std/misc/ports
        :std/encoding/json
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/compiler/contract-decoder/plan-validator
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/audit
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/proof-audit
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/incremental-witness
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-agent-routes
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-session-routes
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-proof-routes)

(export compiler-safe-substring-primitives-and-remaining-http-hardening-test)

(def (%read-all path)
  (read-file-string path))

(def (%count-lines path)
  (let* ((s (%read-all path))
         (n (string-length s)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        (if (and (fx> n 0) (not (char=? (string-ref s (fx- n 1)) #\newline)))
          (fx+ acc 1)
          acc)
        (lp (fx+ i 1) (if (char=? (string-ref s i) #\newline) (fx+ acc 1) acc))))))

(def (%collect-ss-files dir)
  (let ((out '()))
    (let walk ((d dir))
      (when (file-exists? d)
        (for-each
          (lambda (name)
            (let ((p (string-append d "/" name)))
              (cond
               ((eq? (file-type p) 'directory) (walk p))
               ((and (fx> (string-length name) 3)
                     (string=? (substring name (fx- (string-length name) 3) (string-length name)) ".ss"))
                (set! out (cons p out))))))
          (directory-files d))))
    out))

(def (%max-loc dir)
  (let lp ((fs (%collect-ss-files dir)) (m 0))
    (if (null? fs) m (lp (cdr fs) (max m (%count-lines (car fs)))))))

(def (%count-bare-string-contains dirs)
  (let ((cnt 0))
    (for-each
      (lambda (dir)
        (for-each
          (lambda (p)
            (let ((txt (%read-all p)))
              (when (or (rc-string-contains? txt "(string-contains ")
                        (rc-string-contains? txt "(string-contains-ci "))
                (set! cnt (fx+ cnt 1)))))
          (%collect-ss-files dir)))
      dirs)
    cnt))

(def (%capture-http-resp proc)
  (let-values (((r w) (open-u8vector-pipe)))
    (proc w)
    (close-output-port w)
    (let* ((bytes (let lp ((acc '()))
                    (let ((b (read-u8 r)))
                      (if (eof-object? b)
                        (list->u8vector (reverse acc))
                        (lp (cons b acc))))))
           (_     (close-input-port r)))
      (utf8->string bytes))))

(def compiler-safe-substring-primitives-and-remaining-http-hardening-test
  (test-suite "ADR-0172 compiler-safe substring primitives and remaining HTTP/timeline hardening"

    (test-case "REQ-JPROTO-76: compiler-safe rc-string-contains-at and live optimize: #t tool-call extraction"
      ;; Exact index scanning
      (check (rc-string-contains-at "hello <tool_call> world" "<tool_call>" 0) => 6)
      (check (rc-string-contains-at "abc abc abc" "abc" 1) => 4)
      (check (rc-string-contains-at "abc abc abc" "abc" 5) => 8)
      (check (rc-string-contains-at "abc" "abc" 1) => #f)
      (check (rc-string-contains-at "abc" "" 2) => 2)
      (check (rc-string-contains-at "abc" "a" -1) => #f)
      (check (rc-string-contains-at "abc" "a" 99) => #f)
      (check (rc-string-contains? "qwen4-35b-a3b" "qwen") => #t)
      (check (rc-string-contains? "qwen4-35b-a3b" "gemma") => #f)
      ;; Live compiled optimize: #t tool-call extraction (previously returned #f!)
      (let* ((ts (parse-openai-tools-spec
                   (hash ("tools" (list (hash ("type" "function")
                                              ("function" (hash ("name" "get_weather")
                                                                ("parameters" (hash ("type" "object"))))))))
                         ("tool_choice" "auto"))))
             (raw "Sure! <tool_call>{\"name\":\"get_weather\",\"arguments\":{\"city\":\"Tokyo\"}}</tool_call> done.")
             (calls (extract-openai-tool-calls ts "req-p101" raw)))
        (check (list? calls) => #t)
        (check (length calls) => 1)
        (let* ((c0 (car calls))
               (fn (hash-get c0 "function")))
          (check (hash-get c0 "type") => "function")
          (check (hash-get fn "name") => "get_weather"))))

    (test-case "REQ-JPROTO-77 & REQ-JPROTO-78: anchored HTTP request-line matcher and query string extractor"
      ;; Anchored HTTP/1.1 request-line matcher
      (check (rc-http-request-line-match? "GET /health HTTP/1.1" "GET" "/health") => #t)
      (check (rc-http-request-line-match? "GET /v1/sessions/tree?session_id=s1 HTTP/1.1" "GET" "/v1/sessions/tree") => #t)
      (check (rc-http-request-line-match? "POST /v1/chat/completions HTTP/1.1" "POST" "/v1/chat/completions") => #t)
      ;; Block suffix hijacking and query-string route smuggling
      (check (rc-http-request-line-match? "POST /v1/chat/completions-evil HTTP/1.1" "POST" "/v1/chat/completions") => #f)
      (check (rc-http-request-line-match? "GET /v1/sessions/tree/extra HTTP/1.1" "GET" "/v1/sessions/tree") => #f)
      (check (rc-http-request-line-match? "GET /evil?q=GET /health HTTP/1.1" "GET" "/health") => #f)
      (check (rc-http-request-line-match? "GET /v1/chat/completions HTTP/1.1" "POST" "/v1/chat/completions") => #f)
      ;; Anchored query-parameter string extractor
      (check (rc-query-string "GET /v1/sessions/tree?session_id=alpha HTTP/1.1" "session_id" "default") => "alpha")
      (check (rc-query-string "GET /v1/sessions/audit?foo=1&session_id=beta&bar=2 HTTP/1.1" "session_id" "default") => "beta")
      (check (rc-query-string "GET /v1/sessions/tree?not_session_id=evil HTTP/1.1" "session_id" "default") => "default")
      (check (rc-query-string "GET /v1/sessions/tree/session_id=evil HTTP/1.1" "session_id" "default") => "default")
      (check (rc-query-string "GET /v1/sessions/tree?session_id= HTTP/1.1" "session_id" "default") => "default"))

    (test-case "REQ-JPROTO-79: proof-audit and incremental-witness block domain_tag: false, flonum, and non-string path"
      (let ((tl (make-policy-bound-timeline)))
        ;; proof-audit: POST /v1/timelines/dirty-cone
        (let-values (((c1 _ct1 b1) (dispatch-policy-proof-audit-route
                                     tl "POST" "/v1/timelines/dirty-cone"
                                     "{\"bundle_id\":\"b1\",\"domain_tag\":false}"))
                     ((c2 _ct2 b2) (dispatch-policy-proof-audit-route
                                     tl "POST" "/v1/timelines/dirty-cone"
                                     "{\"bundle_id\":\"b1\",\"domain_tag\":101.0}"))
                     ((c3 _ct3 b3) (dispatch-policy-proof-audit-route
                                     tl "POST" "/v1/timelines/dirty-cone"
                                     "{\"bundle_id\":123,\"old_policy_seal\":\"ps1\"}"))
                     ((c4 _ct4 b4) (dispatch-policy-proof-audit-route
                                     tl "POST" "/v1/timelines/dirty-cone"
                                     "{bad")))
          (check c1 => 400)
          (check c2 => 400)
          (check c3 => 400)
          (check c4 => 400)
          (check (rc-string-contains? b1 "invalid-dirty-cone-parameter") => #t))
        ;; Direct Scheme API also rejects flonum domain-tag
        (let-values (((ok? code _rep) (compute-policy-swap-dirty-cone tl bundle-id: "b1" domain-tag: 101.0)))
          (check ok? => #f)
          (check code => 400))
        ;; incremental-witness: POST /v1/timelines/diff-snapshots
        (let-values (((d1 _ct1 _b1) (dispatch-policy-incremental-proof-route
                                      tl "POST" "/v1/timelines/diff-snapshots"
                                      "{\"left_path\":123,\"right_path\":\"live\"}"))
                     ((d2 _ct2 _b2) (dispatch-policy-incremental-proof-route
                                      tl "POST" "/v1/timelines/diff-snapshots"
                                      "{\"left_path\":\"live\",\"right_path\":\"live\",\"domain_tag\":false}"))
                     ((d3 _ct3 _b3) (dispatch-policy-incremental-proof-route
                                      tl "POST" "/v1/timelines/diff-snapshots"
                                      "{\"left_path\":\"live\",\"right_path\":\"live\",\"domain_tag\":101.0}"))
                     ((d4 _ct4 _b4) (dispatch-policy-incremental-proof-route
                                      tl "POST" "/v1/timelines/diff-snapshots"
                                      "{\"left_path\":\"live\",\"right_path\":\"live\"}")))
          (check d1 => 400)
          (check d2 => 400)
          (check d3 => 400)
          (check d4 => 200))))

    (test-case "REQ-JPROTO-80: pre-admission strict JSON & bool rejection on delimited-control routes"
      ;; Strict JSON body parser
      (check (hash-table? (http-parse-json-strict "")) => #t)
      (check (hash-table? (http-parse-json-strict "   \r\n ")) => #t)
      (check (hash-table? (http-parse-json-strict "{\"a\":1}")) => #t)
      (check (http-parse-json-strict "{bad") => #f)
      (check (http-parse-json-strict "[1,2,3]") => #f)
      (check (http-parse-json-strict "42") => #f)
      ;; Pre-admission rejections MUST NOT invoke `with-admission!`
      (let* ((admit-calls (box 0))
             (with-admit! (lambda (_gw thunk)
                            (set-box! admit-calls (fx+ (unbox admit-calls) 1))
                            (thunk)))
             (fake-gw (.o timeline-store: (make-session-timeline-store)
                          proof-cache: (make-proof-oracle-cache))))
        ;; 1. handle-http-fork!: malformed JSON + flonum max_tokens
        (let ((r1 (%capture-http-resp (lambda (w) (handle-http-fork! fake-gw w "{bad" with-admit!))))
              (r2 (%capture-http-resp (lambda (w) (handle-http-fork! fake-gw w "{\"max_tokens\":6.0}" with-admit!)))))
          (check (rc-string-contains? r1 "400 Bad Request") => #t)
          (check (rc-string-contains? r2 "400 Bad Request") => #t))
        ;; 2. handle-http-hibernate!: bool pre_tokens
        (let ((r3 (%capture-http-resp (lambda (w) (handle-http-hibernate! fake-gw w "{\"pre_tokens\":false}" with-admit!)))))
          (check (rc-string-contains? r3 "400 Bad Request") => #t))
        ;; 3. handle-http-session-auto-merge!: stringified bool "false" on stream
        (let ((r4 (%capture-http-resp (lambda (w) (handle-http-session-auto-merge! fake-gw w "{\"stream\":\"false\"}" with-admit!)))))
          (check (rc-string-contains? r4 "400 Bad Request") => #t))
        ;; 4. handle-http-session-verified-merge!: stringified bool on bypass_cache + flonum target_turn
        (let ((r5 (%capture-http-resp (lambda (w) (handle-http-session-verified-merge! fake-gw w "{\"bypass_cache\":\"true\"}" with-admit!))))
              (r6 (%capture-http-resp (lambda (w) (handle-http-session-verified-merge! fake-gw w "{\"target_turn\":1.0}" with-admit!)))))
          (check (rc-string-contains? r5 "400 Bad Request") => #t)
          (check (rc-string-contains? r6 "400 Bad Request") => #t))
        ;; 5. handle-http-session-verified-workflow!: stringified "false" on require_verified_tail + non-hash task
        (let ((r7 (%capture-http-resp (lambda (w) (handle-http-session-verified-workflow! fake-gw w "{\"require_verified_tail\":\"false\",\"tasks\":[{\"id\":\"t1\"}]}" with-admit!))))
              (r8 (%capture-http-resp (lambda (w) (handle-http-session-verified-workflow! fake-gw w "{\"tasks\":[\"not-a-hash\"]}" with-admit!)))))
          (check (rc-string-contains? r7 "400 Bad Request") => #t)
          (check (rc-string-contains? r8 "400 Bad Request") => #t))
        ;; 6. handle-http-session-reverify-cone!: stringified "false" on execute + mixed int in seed_keys
        (let ((r9  (%capture-http-resp (lambda (w) (handle-http-session-reverify-cone! fake-gw w "{\"execute\":\"false\",\"seed_keys\":[\"k1\"]}" with-admit!))))
              (r10 (%capture-http-resp (lambda (w) (handle-http-session-reverify-cone! fake-gw w "{\"seed_keys\":[\"k1\",42]}" with-admit!)))))
          (check (rc-string-contains? r9 "400 Bad Request") => #t)
          (check (rc-string-contains? r10 "400 Bad Request") => #t))
        ;; 7. handle-http-session-tree! & handle-http-session-audit!: sibling query hijack does NOT match & malformed body -> 400
        (let ((r11 (%capture-http-resp (lambda (w) (handle-http-session-tree! fake-gw w "GET /v1/sessions/tree?not_session_id=x HTTP/1.1" "{bad"))))
              (r12 (%capture-http-resp (lambda (w) (handle-http-session-audit! fake-gw w "GET /v1/sessions/audit?not_session_id=x HTTP/1.1" "{bad")))))
          (check (rc-string-contains? r11 "400 Bad Request") => #t)
          (check (rc-string-contains? r12 "400 Bad Request") => #t))
        ;; Zero big-MoE admission mutex acquisitions across all 12 invalid requests!
        (check (unbox admit-calls) => 0)))

    (test-case "Source-level structural invariants: zero bare string-contains, anchored http-sse, LOC ceilings"
      (let* ((bare-sc (%count-bare-string-contains '("compiler" "profiles" "runtime" "server")))
             (sse-txt (%read-all "server/http-plane/features/delimited-gateway/http-sse.ss"))
             (unanch-sse (or (rc-string-contains? sse-txt "(http-str-contains? rl \"GET ")
                             (rc-string-contains? sse-txt "(http-str-contains? rl \"POST ")))
             (b-loc   (%count-lines "build.ss"))
             (max-res (%max-loc "runtime/residency"))
             (max-srv (%max-loc "server")))
        (displayln "ADR-0172-GATE | bare_string_contains=" bare-sc
                   " | unanchored_http_sse=" unanch-sse
                   " | build_ss_loc=" b-loc
                   " | max_res=" max-res
                   " | max_srv=" max-srv)
        (check bare-sc => 0)
        (check unanch-sse => #f)
        (check (<= b-loc 60) => #t)
        (check (< max-res 800) => #t)
        (check (< max-srv 800) => #t)))))
