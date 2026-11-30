;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Compile the bounded Qwen witness. Capability rows describe the adapters
;;; in this witness and carry no qualification for other models or devices.
(import (only-in :clan/poo/object .o .@)
        :gerbil-ascent/program/scheme-language :std/encoding/json)
(def input (string->json (read-line) (JSONReadOptions key-as-symbol: #f object-as-hash: #t)))
(def model (hash-ref input "config"))
(def spec
  (.o identity: (hash-ref input "identity") family: (hash-ref model "model_type")
      heads: (hash-ref model "num_attention_heads") kv-heads: (hash-ref model "num_key_value_heads")
      width: (hash-ref model "hidden_size") tokenizer: (hash-ref input "tokenizer")
      theta: (hash-ref model "rope_theta")))
(unless (and (equal? (.@ spec family) "qwen2") (= (.@ spec width) 896)
             (= (.@ spec heads) 14) (= (.@ spec kv-heads) 2) (= (.@ spec theta) 1000000)
             (= (hash-ref model "num_hidden_layers") 24) (= (hash-ref model "vocab_size") 151936)
             (= (hash-ref model "intermediate_size") 4864))
  (error "model outside witness profile"))

(def (node tag reads writes effect barrier done)
  (hash ("op" tag) ("reads" reads) ("writes" writes) ("effect" effect) ("boundary" barrier)
        ("completion" done) ("numeric" (if (equal? tag "step") "q4-greedy" "exact-control"))))
(def decode (node "step" '("weights" "kv@in" "pending") '("kv@out" "proposal") "state" #f "row"))
(def checkpoint (node "capture" '("state" "proposal" "frontier") '("cut") "capture" #t "root-held"))
(def validate (node "validate" '("proposal" "replays") '("accepted") "verify" #t "verdict"))
(def publish (node "commit" '("accepted" "frontier") '("frontier") "external" #t "stable-segment"))
(def program (list decode checkpoint decode checkpoint decode validate publish))
(def logical (hash ("model" (.@ spec identity)) ("tokenizer" (.@ spec tokenizer))
                   ("state" "causal-dense-kv") ("sampler" "greedy") ("nodes" program)))

(def rules
  (relational-program
   (relation region (id backend encoding first last) '())
   (relation supports (backend encoding) '())
   (relation cutpoint (idx) '())
   (relation crosses (id))
   (relation admitted (id))
   (rule (crosses ?id) (region ?id ?b ?enc ?a ?z) (cutpoint ?p)
         (where (< ?a ?p)) (where (< ?p ?z)))
   (rule (crosses ?id) (region ?id ?b ?enc ?a ?z) (cutpoint ?a))
   (rule (crosses ?id) (region ?id ?b ?enc ?a ?z) (cutpoint ?z))
   (rule (admitted ?id) (region ?id ?b ?enc ?a ?z) (supports ?b ?enc) (not (crosses ?id)))
   (limits 48 48 96)))
(def barriers
  (let scan ((ops program) (i 0))
    (cond ((null? ops) '())
          ((hash-ref (car ops) "boundary") (cons (list i) (scan (cdr ops) (1+ i))))
          (else (scan (cdr ops) (1+ i))))))
;; At nodes 0,2,4 choose independent stateful steps. The [2,4] candidate
;; hides the cut that must expose an intermediate KV root. Native CPU batch
;; (target 3) accepts F32 weights; the witness inputs are Q4 (encoding 4).
(def rows '((10 1 4 0 0) (11 1 4 2 2) (12 1 4 4 4)
            (20 2 4 0 0) (21 2 4 2 2) (22 2 4 4 4)
            (30 2 4 2 4) (31 3 4 2 2) (32 2 4 1 2)))
(def session (relational-open-program-session rules))
(relational-program-transaction! session
  (list (cons 'region rows) '(supports (1 4) (2 4) (3 32)) (cons 'cutpoint barriers)))
(def legal (map car (relational-program-query (relational-program-session-run session) 'admitted)))
(unless (and (= (length legal) 6) (not (ormap (lambda (id) (memv id legal)) '(30 31 32))))
  (error "illegal execution cover" legal))
(def (specialize target backend op layout)
  (def code
    (let lower ((nodes program) (i 0))
      (if (null? nodes) '()
        (let (name (hash-ref (car nodes) "op"))
          (cons (if (equal? name "step")
                  (begin
                    (unless (ormap (lambda (r) (and (= (cadr r) backend) (= (list-ref r 3) i)
                                                       (= (list-ref r 4) i) (memv (car r) legal))) rows)
                      (error "uncovered stateful step" i target))
                    op) name)
                (lower (cdr nodes) (1+ i)))))))
  (hash ("target" target) ("logical_model" (.@ spec identity)) ("layout" layout)
        ("step" op) ("code" code) ("batch" 1) ("max_position" 2)
        ("kv_dtype" "f16") ("accumulate" "f32") ("guarantee" "greedy-token witness")))
(displayln
 (json->string
  (hash ("logical" logical) ("rejected" '("step/capture/step fusion" "native CPU batch with Q4 weights"
                                          "fusion beginning at capture"))
        ("cpu" (specialize "cpu" 1 "numpy-q4-forward" "immutable-token-kv"))
        ("metal" (specialize "metal" 2 "metal-q4-submit-retire" "paged-kv-16")))))
