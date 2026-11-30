// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package InheritedQuery {
    private import ScalarValues::*;
    item def SlotProgram {
        doc /* POO supplies the materialized query key and its complete ordered
           subsequence of contributors from the checked class precedence list.
           An identity interns the declaration's actual default and method for
           this key, with captured bindings. Absence of either is significant. */
        attribute domainId : Integer;
        attribute keyId : Integer;
        attribute semanticsId : Integer;
        attribute complete : Boolean;
        attribute contributors : Integer[0..*] ordered nonunique;
    }
    calc def SameOpenSlot {
        in item a : SlotProgram; in item b : SlotProgram; return : Boolean;
        attribute n : Integer = a.contributors->SequenceFunctions::size();
        if not a.complete or not b.complete or a.domainId != b.domainId or a.keyId != b.keyId or
            a.semanticsId != b.semanticsId or n != b.contributors->SequenceFunctions::size()
        ? false else if n == 0 ? true else (1..n)->ControlFunctions::forAll { in i : Integer;
            a.contributors#(i) >= 0 and a.contributors#(i) == b.contributors#(i) }
    }
    calc def MayReuseSlotValue {
        doc /* A sufficient hit path. The read proof includes the active receiver's
           transitive reads, observations of absence, captured state and any
           effects. An opaque dependency cannot supply this proof. Without it the
           actor may apply the shared open program to the current final self. */
        in item a : SlotProgram; in item b : SlotProgram;
        in observedReadClosureEqual : Boolean; return : Boolean;
        SameOpenSlot(a,b) and observedReadClosureEqual
    }
    item def StateRegionReads {
        doc /* Graph IR lowers a C4-resolved producer for a layer and span.
           The registered locality law covers every source that can change its
           K/V bytes, including effective receiver reads, positions and any
           contextual inputs. Identities of weights and numeric semantics are
           part of the producer binding. */
        attribute producerBinding : Integer;
        attribute readKeys : Integer[0..*] ordered;
        attribute localityCertified : Boolean;
    }
}
