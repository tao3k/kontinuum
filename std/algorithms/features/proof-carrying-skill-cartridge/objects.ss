;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../proof-carrying-skill-cartridge.ss")

(export proof-carrying-skill-cartridge-feature EnableProofCarryingSkillCartridge)

(def %cartridge-engine ProofCarryingSkillCartridgeEngine.)

(.def proof-carrying-skill-cartridge-feature
  feature: 'proof-carrying-skill-cartridge
  implementation: 'zero-trust-o1-revocation-cartridge-bank-and-collapse-bridge
  ProofCarryingSkillCartridgeEngine.: %cartridge-engine)

(def (EnableProofCarryingSkillCartridge (inherited :~ object?))
  (.mix (.o proof-carrying-skill-cartridge: proof-carrying-skill-cartridge-feature)
        inherited))
