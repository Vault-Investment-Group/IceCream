//
//  CKRecordRecoverable.swift
//  IceCream
//
//  Created by 蔡越 on 26/05/2018.
//

import CloudKit
import RealmSwift

public protocol CKRecordRecoverable {
    
}

/// TV Club fork (tvclub.13): one pulled batch's records without a usable primary-key field
/// (`CKRecordRecoverable.withValidPrimaryKey`), reported once by the batch (`SyncEvent.pulledRecordKeyInvalid`).
final class PulledKeyTally {
    var repaired = 0
    var dropped = 0

    /// Reports the batch's counts once, when either isn't zero.
    func report(recordType: String) {
        guard repaired > 0 || dropped > 0 else { return }
        SyncEngine.eventReporter?(.pulledRecordKeyInvalid(recordType: recordType, repaired: repaired, dropped: dropped))
    }
}

extension CKRecordRecoverable where Self: Object {
    static func parseFromRecord<U: Object, V: Object, W: Object>(
        record: CKRecord,
        realm: Realm,
        notificationToken: NotificationToken?,
        pendingUTypeRelationshipsWorker: PendingRelationshipsWorker<U>,
        pendingVTypeRelationshipsWorker: PendingRelationshipsWorker<V>,
        pendingWTypeRelationshipsWorker: PendingRelationshipsWorker<W>,
        keyTally: PulledKeyTally? = nil
    ) -> Self? {
        let o = Self()
        for prop in o.objectSchema.properties {
            var recordValue: Any?
            
            if prop.isArray {
                switch prop.type {
                case .int:
                    guard let value = record.value(forKey: prop.name) as? [Int] else { break }
                    let list = List<Int>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .string:
                    guard let value = record.value(forKey: prop.name) as? [String] else { break }
                    let list = List<String>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .bool:
                    guard let value = record.value(forKey: prop.name) as? [Bool] else { break }
                    let list = List<Bool>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .float:
                    guard let value = record.value(forKey: prop.name) as? [Float] else { break }
                    let list = List<Float>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .double:
                    guard let value = record.value(forKey: prop.name) as? [Double] else { break }
                    let list = List<Double>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .data:
                    guard let value = record.value(forKey: prop.name) as? [Data] else { break }
                    let list = List<Data>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .date:
                    guard let value = record.value(forKey: prop.name) as? [Date] else { break }
                    let list = List<Date>()
                    list.append(objectsIn: value)
                    recordValue = list
                case .object:
                    guard let value = record.value(forKey: prop.name) as? [CKRecord.Reference] else { break }
                    
                    let uList = List<U>()
                    let vList = List<V>()
                    let wList = List<W>()
                    
                    for reference in value {
                        if let objectClassName = prop.objectClassName,
                           let schema = realm.schema.objectSchema.first(where: { $0.className == objectClassName }),
                           let primaryKeyValue = primaryKeyForRecordID(recordID: reference.recordID, schema: schema) as? AnyHashable {
                            if schema.className == U.className() {
                                if let existObject = realm.object(ofType: U.self, forPrimaryKey: primaryKeyValue) {
                                    uList.append(existObject)
                                } else {
                                    pendingUTypeRelationshipsWorker.addToPendingList(elementPrimaryKeyValue: primaryKeyValue, propertyName: prop.name, owner: o)
                                }
                            }
                            
                            if schema.className == V.className() {
                                if let existObject = realm.object(ofType: V.self, forPrimaryKey: primaryKeyValue) {
                                    vList.append(existObject)
                                } else {
                                    pendingVTypeRelationshipsWorker.addToPendingList(elementPrimaryKeyValue: primaryKeyValue, propertyName: prop.name, owner: o)
                                }
                            }
                            
                            if schema.className == W.className() {
                                if let existObject = realm.object(ofType: W.self, forPrimaryKey: primaryKeyValue) {
                                    wList.append(existObject)
                                } else {
                                    pendingWTypeRelationshipsWorker.addToPendingList(elementPrimaryKeyValue: primaryKeyValue, propertyName: prop.name, owner: o)
                                }
                            }
                            
                        }
                    }
                    
                    if prop.objectClassName == U.className() {
                        recordValue = uList
                    }
                    
                    if prop.objectClassName == V.className() {
                        recordValue = vList
                    }
                    
                    if prop.objectClassName == W.className() {
                        recordValue = wList
                    }
                    
                default:
                    break
                }
                o.setValue(recordValue, forKey: prop.name)
                continue
            }
            
            switch prop.type {
            case .int:
                recordValue = record.value(forKey: prop.name) as? Int
            case .string:
                recordValue = record.value(forKey: prop.name) as? String
            case .bool:
                recordValue = record.value(forKey: prop.name) as? Bool
            case .date:
                recordValue = record.value(forKey: prop.name) as? Date
            case .float:
                recordValue = record.value(forKey: prop.name) as? Float
            case .double:
                recordValue = record.value(forKey: prop.name) as? Double
            case .data:
                recordValue = record.value(forKey: prop.name) as? Data
            case .object:
                if let asset = record.value(forKey: prop.name) as? CKAsset {
                    recordValue = CreamAsset.parse(from: prop.name, record: record, asset: asset)
                } else if let owner = record.value(forKey: prop.name) as? CKRecord.Reference,
                    let ownerType = prop.objectClassName,
                    let schema = realm.schema.objectSchema.first(where: { $0.className == ownerType })
                {
                    primaryKeyForRecordID(recordID: owner.recordID, schema: schema).flatMap {
                        recordValue = realm.dynamicObject(ofType: ownerType, forPrimaryKey: $0)
                    }
                    // Because we use the primaryKey as recordName when object converting to CKRecord
                }
            default:
                print("Other types will be supported in the future.")
            }
            if recordValue != nil || (recordValue == nil && prop.isOptional) {
                o.setValue(recordValue, forKey: prop.name)
            }
        }
        return withValidPrimaryKey(o, record: record, tally: keyTally)
    }

    /// TV Club fork (tvclub.13): the primary key comes from the record's field of that name, not its record name. A field
    /// that's missing, not of the key's type, or empty would write a row whose key can't name a record, and the push or
    /// the observer would build a `CKRecord.ID` from it. So such a row takes its record name when that's a valid key, and
    /// otherwise isn't written (nil). Each is counted in `tally`, which its batch reports once
    /// (`SyncEvent.pulledRecordKeyInvalid`).
    static func withValidPrimaryKey(_ o: Self, record: CKRecord, tally: PulledKeyTally?) -> Self? {
        guard let primaryKeyProperty = o.objectSchema.primaryKeyProperty else { return o }
        let name = primaryKeyProperty.name
        switch primaryKeyProperty.type {
        case .string:
            if let value = record.value(forKey: name) as? String, IceCreamRecordName.isValid(value) { return o }
        case .int:
            if record.value(forKey: name) is Int { return o }
        default:
            return o
        }
        let fallback = primaryKeyForRecordID(recordID: record.recordID, schema: o.objectSchema)
        let repaired: Bool
        switch fallback {
        case let key as String: repaired = IceCreamRecordName.isValid(key)
        case is Int: repaired = true
        default: repaired = false
        }
        if repaired { tally?.repaired += 1 } else { tally?.dropped += 1 }
        guard repaired, let key = fallback else { return nil }
        o.setValue(key, forKey: name)
        return o
    }
    
    /// The primaryKey in Realm could be type of Int or String. However the `recordName` is a String type, we need to make a check.
    /// The reversed process happens in `recordID` property in `CKRecordConvertible` protocol.
    ///
    /// - Parameter recordID: the recordID that CloudKit sent to us
    /// - Returns: the specific value of primaryKey in Realm
    static func primaryKeyForRecordID(recordID: CKRecord.ID, schema: ObjectSchema? = nil) -> Any? {
        let schema = schema ?? Self().objectSchema
        guard let objectPrimaryKeyType = schema.primaryKeyProperty?.type else { return nil }
        switch objectPrimaryKeyType {
        case .string:
            return recordID.recordName
        case .int:
            return Int(recordID.recordName)
        default:
            fatalError("The type of object primaryKey should be String or Int")
        }
    }
}
