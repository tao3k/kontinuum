;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import :std/control :std/encoding/json :std/string/uuid :std/sync/completion
        "./fact-store.ss")
(export make-plan-owner plan-owner-call)

(def await-revision (make-effect 'await-plan-revision))
(defstruct native-plan (cuts tool-calls) final: #t)
(def wire-options (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; The tool records the budget authorization before the supplier is chosen.
;; A receipt belongs to the budget clause and remains valid on substitution.
(def (start-clause! ledger plan id spec revision)
  (def name (hash-ref spec "id"))
  (def budget (hash-ref spec "budget"))
  (def write-id (uuid->string (random-uuid)))
  (native-plan-tool-calls-set! plan (1+ (native-plan-tool-calls plan)))
  (def receipt
    (cdr (fact-store-commit-write! ledger write-id name id "record-budget-authorization" #f
                                   (hash ("clause" name) ("budget" budget)))))
  (with-handler
   (((await-revision k row) (cons k row))
    (return: (v) v))
   (let next ((quote (hash-ref spec "quote")) (at revision) (runs 1) (from #f))
     (def row (hash ("id" name) ("quote" quote) ("budget" budget) ("receipt" receipt)
                    ("evaluations" runs) ("resumes" (1- runs))
                    ("checkpoint_revision" at) ("resumed_from" from)))
     ;; The handle captured here is the one retained after the response.
     (let (change (perform await-revision row))
       (next (car change) (cdr change) (1+ runs) at)))))

(def (execute! ledger plans msg)
  (def op (hash-ref msg "op"))
  (def id (hash-ref msg "plan_id"))
  (cond
   ((equal? op "close")
    (hash-remove! plans id)
    (hash ("closed" id)))
   (else
    (def start? (equal? op "start"))
    (unless (or start? (equal? op "resume")) (error "unexpected semantic operation" op))
    (def plan (if start? (make-native-plan (make-hash-table) 0) (hash-ref plans id)))
    (def cuts (native-plan-cuts plan))
    (def revision (hash-ref msg "revision"))
    (def results
      (map (lambda (spec)
             (def name (hash-ref spec "id"))
             (def saved
               (if start? (start-clause! ledger plan id spec revision)
                 (resume (hash-ref cuts name) (cons (hash-ref spec "quote") revision))))
             (hash-put! cuts name (car saved))
             (cdr saved))
           (hash-ref msg "work")))
    (when start? (hash-put! plans id plan))
    (hash ("results" results) ("tool_calls" (native-plan-tool-calls plan))))))

(def (semantic-process)
  ;; The dependency cohort is compiled by its own Gerbil. Do not dlopen its
  ;; Gambit modules in the native SMP server or inherit the server's heap flags.
  (open-process
   [path: "/usr/bin/env"
    arguments: ["-u" "GERBIL_HOME" "-u" "GAMBOPT" "-u" "GERBIL_PATH"
                (string-append "GERBIL_LOADPATH=" (getenv "KONTINUUM_PLAN_LOADPATH"))
                (getenv "KONTINUUM_PLAN_GERBIL" "gerbil") "-:max-heap=2G,debug=q"
                (getenv "KONTINUUM_PLAN_SOURCE" "server/http-gateway/plan-semantics.ss")]
    stdin-redirection: #t stdout-redirection: #t stderr-redirection: #f]))

(def (exchange! process ledger plans command)
  (let loop ((packet command))
    (display (json->string packet) process)
    (newline process)
    (force-output process)
    (let (line (read-line process))
      (when (eof-object? line) (error "semantic owner closed its reply pipe"))
      (let (msg (string->json line wire-options))
        (if (hash-key? msg "op")
          (loop (execute! ledger plans msg))
          msg)))))

(def (make-plan-owner ledger)
  ;; Only this carrier touches the pipe and one-shot continuations. Concurrent
  ;; HTTP calls (including retries) queue behind the entire publish operation.
  (spawn
   (lambda ()
     (def plans (make-hash-table))
     (def process #f)
     (def failed? #f)
     (let loop ()
       (match (thread-receive)
         ([reply . command]
          (def result
            (with-catch
             (lambda (e)
               ;; Losing an acknowledgement makes a native one-shot ambiguous.
               ;; Never relaunch an empty owner and replay effects in its place.
               (set! failed? #t)
               (when process (close-port process) (set! process #f))
               (display-exception e (current-error-port))
               (hash ("status" 503) ("body" (hash ("error" "plan owner unavailable")))))
             (lambda ()
               (cond
                (failed? (hash ("status" 503) ("body" (hash ("error" "plan owner unavailable")))))
                (else
                 (unless process (set! process (semantic-process)))
                 (exchange! process ledger plans command))))))
          (completion-post! reply result)))
       (loop)))))

(def (plan-owner-call owner action id body)
  (def reply (make-completion))
  (thread-send owner (cons reply (hash ("action" action) ("id" id) ("body" body))))
  (completion-wait! reply))
