;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `/v1/timelines/*`
;;; (`server/http-plane/features/microkernel-gateway/timeline-binding.ss`).
;;; Core atomic FNV-64 policy-bound timeline engine lives in
;;; `Runtime.residency` `(residency +policy-timeline)`.

(import (only-in :clan/poo/object .call object?)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export timeline-route-admitted?
        timeline-safe-disk-path?
        dispatch-policy-timeline-route)

(def +timeline-json-content-type+ "application/json")
(def +timeline-min-domain-tag+ (- +rc-max-u64+))

;; Load-time immutable O(1) POST route dispatch table (zero runtime mutation).
(def +timeline-post-route-table+
  (let ((ht (make-hash-table)))
    (hash-put! ht "/v1/timelines/record" 'record)
    (hash-put! ht "/v1/timelines/rewind" 'rewind)
    (hash-put! ht "/v1/timelines/fork"   'fork)
    (hash-put! ht "/v1/timelines/merge"  'merge)
    (hash-put! ht "/v1/timelines/save"   'save)
    (hash-put! ht "/v1/timelines/load"   'load)
    ht))

(def (timeline-route-admitted? (method : :string) (path : :string)) => :boolean
  (cond
   ((string=? method "GET")
    (string=? path "/v1/timelines"))
   ((string=? method "POST")
    (if (hash-get +timeline-post-route-table+ path) #t #f))
   (else #f)))

;; Single-pass zero-allocation path validator rejecting empty paths, NUL bytes,
;; and parent-directory traversal (`..`) segments fail-closed.
(def (timeline-safe-disk-path? p) => :boolean
  (if (not (string? p))
    #f
    (let ((n (string-length p)))
      (if (fx= n 0)
        #f
        (if (let lp ((i 0) (seg-start 0))
              (if (fx>= i n)
                (not (and (fx= (fx- n seg-start) 2)
                          (char=? (string-ref p seg-start) #\.)
                          (char=? (string-ref p (fx+ seg-start 1)) #\.)))
                (let ((ch (string-ref p i)))
                  (cond
                   ((char=? ch #\nul) #f)
                   ((or (char=? ch #\/) (char=? ch #\\))
                    (if (and (fx= (fx- i seg-start) 2)
                             (char=? (string-ref p seg-start) #\.)
                             (char=? (string-ref p (fx+ seg-start 1)) #\.))
                      #f
                      (lp (fx+ i 1) (fx+ i 1))))
                   (else (lp (fx+ i 1) seg-start))))))
          #t
          #f)))))

;; Fail-closed required non-empty JSON string extractor (zero list allocation).
(def (%rc-req-nonempty-string j (key : :string))
  (let ((v (rc-opt-string j key 'invalid)))
    (if (and (string? v) (fx> (string-length v) 0))
      v
      'invalid)))

(def (%tl-resp (ok? : :boolean) (code : :fixnum) payload)
  (let ((body (if (hash-table? payload)
                (begin (hash-put! payload "ok" ok?) payload)
                (let ((h (make-hash-table)))
                  (hash-put! h "ok" ok?)
                  (hash-put! h (if ok? "result" "error")
                             (if (symbol? payload) (symbol->string payload) payload))
                  h))))
    (values code +timeline-json-content-type+ (tl-to-json body))))

;; Composable IoC HTTP router for `/v1/timelines/*` with O(1) route lookup,
;; zero-alloc validation guards, and fail-closed unavailable/path checks.
(def (dispatch-policy-timeline-route tl cp (method : :string) (path : :string) (body : :string))
  (cond
   ((and (string=? method "GET") (string=? path "/v1/timelines"))
    (if (not (object? tl))
      (%tl-resp #f 503 'timeline-unavailable)
      (%tl-resp #t 200 (.call tl .summary))))
   ((string=? method "POST")
    (let ((action (hash-get +timeline-post-route-table+ path)))
      (cond
       ((not action) #f)
       ((not (object? tl))
        (%tl-resp #f 503 'timeline-unavailable))
       ((eq? action 'record)
        (let* ((j    (tl-parse-json body))
               (sid  (%rc-req-nonempty-string j "session_id"))
               (ctok (rc-opt-exact-int j "cursor_tok" 'invalid 0 +rc-max-u32+))
               (mdl  (%rc-req-nonempty-string j "model"))
               (dtag (rc-opt-exact-int j "domain_tag" 'invalid +timeline-min-domain-tag+ +rc-max-u64+))
               (kvt  (rc-opt-string j "kv_tier" "fp32"))
               (cut  (rc-opt-exact-int j "idwr_cut_seal" 0 0 +rc-max-u64+)))
          (if (or (eq? sid 'invalid) (eq? ctok 'invalid) (eq? mdl 'invalid)
                  (eq? dtag 'invalid) (eq? kvt 'invalid) (eq? cut 'invalid))
            (%tl-resp #f 400 'missing-required-fields)
            (let-values (((ok? code res)
                          (.call tl .record-turn! sid ctok mdl dtag cp
                                 kv-tier: kvt
                                 idwr-cut-seal: cut)))
              (%tl-resp ok? code res)))))
       ((eq? action 'rewind)
        (let* ((j     (tl-parse-json body))
               (sid   (%rc-req-nonempty-string j "session_id"))
               (tturn (rc-opt-exact-int j "target_turn" 'invalid 0 +rc-max-u32+))
               (dtag  (rc-opt-exact-int j "domain_tag" 'invalid +timeline-min-domain-tag+ +rc-max-u64+))
               (tmdl  (rc-opt-string j "target_model" #f))
               (tkvt  (rc-opt-string j "target_kv_tier" #f))
               (xpol? (rc-opt-bool j "allow_cross_policy" #f)))
          (if (or (eq? sid 'invalid) (eq? tturn 'invalid) (eq? dtag 'invalid)
                  (eq? tmdl 'invalid) (eq? tkvt 'invalid) (eq? xpol? 'invalid))
            (%tl-resp #f 400 'missing-required-fields)
            (let-values (((ok? code res)
                          (.call tl .rewind! sid tturn dtag cp
                                 target-model-spec: tmdl
                                 target-kv-tier: tkvt
                                 allow-cross-policy?: xpol?)))
              (%tl-resp ok? code res)))))
       ((eq? action 'fork)
        (let* ((j    (tl-parse-json body))
               (ss   (%rc-req-nonempty-string j "src_session"))
               (at   (rc-opt-exact-int j "at_turn" 'invalid 0 +rc-max-u32+))
               (ds   (%rc-req-nonempty-string j "dst_session"))
               (dtag (rc-opt-exact-int j "domain_tag" 'invalid +timeline-min-domain-tag+ +rc-max-u64+)))
          (if (or (eq? ss 'invalid) (eq? at 'invalid) (eq? ds 'invalid) (eq? dtag 'invalid))
            (%tl-resp #f 400 'missing-required-fields)
            (let-values (((ok? code res) (.call tl .fork-branch! ss at ds dtag)))
              (%tl-resp ok? code res)))))
       ((eq? action 'merge)
        (let* ((j     (tl-parse-json body))
               (ts    (%rc-req-nonempty-string j "target_session"))
               (ls    (%rc-req-nonempty-string j "left_session"))
               (rs    (%rc-req-nonempty-string j "right_session"))
               (dtag  (rc-opt-exact-int j "domain_tag" 'invalid +timeline-min-domain-tag+ +rc-max-u64+))
               (wcur  (rc-opt-exact-int j "winner_cursor" #f 0 +rc-max-u32+))
               (tkvt  (rc-opt-string j "target_kv_tier" #f))
               (xpol? (rc-opt-bool j "allow_cross_policy" #f))
               (mat?  (rc-opt-bool j "materialize" #f)))
          (if (or (eq? ts 'invalid) (eq? ls 'invalid) (eq? rs 'invalid)
                  (eq? dtag 'invalid) (eq? wcur 'invalid) (eq? tkvt 'invalid)
                  (eq? xpol? 'invalid) (eq? mat? 'invalid))
            (%tl-resp #f 400 'missing-required-fields)
            (let-values (((ok? code res)
                          (.call tl .merge-branches! ts ls rs dtag cp
                                 winner-cursor: wcur
                                 target-kv-tier: tkvt
                                 allow-cross-policy?: xpol?
                                 materialize?: mat?)))
              (%tl-resp ok? code res)))))
       ((eq? action 'save)
        (let* ((j   (tl-parse-json body))
               (dir (rc-opt-string j "path" 'invalid)))
          (if (not (timeline-safe-disk-path? dir))
            (%tl-resp #f 400 'missing-path)
            (let-values (((ok? code res) (.call tl .save-disk! dir)))
              (%tl-resp ok? code res)))))
       (else
        (let* ((j   (tl-parse-json body))
               (dir (rc-opt-string j "path" 'invalid)))
          (if (not (timeline-safe-disk-path? dir))
            (%tl-resp #f 400 'missing-path)
            (let-values (((ok? code res) (.call tl .load-disk! dir)))
              (%tl-resp ok? code res))))))))
   (else #f)))
