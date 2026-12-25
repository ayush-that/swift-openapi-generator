//===----------------------------------------------------------------------===//
//
// This source file is part of the SwiftOpenAPIGenerator open source project
//
// Copyright (c) 2023 Apple Inc. and the SwiftOpenAPIGenerator project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of SwiftOpenAPIGenerator project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//
import XCTest
import OpenAPIKit
import Yams
@testable import _OpenAPIGeneratorCore

class Test_MultipartContentInspector: Test_Core {
    func testSerializationStrategy() throws {
        let translator = makeTypesTranslator()
        func _test(
            schemaIn: JSONSchema,
            encoding: OpenAPI.Content.Encoding? = nil,
            source: MultipartPartInfo.ContentTypeSource,
            repetition: MultipartPartInfo.RepetitionKind,
            schemaOut: JSONSchema,
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            let (info, actualSchemaOut) = try XCTUnwrap(
                translator.parseMultipartPartInfo(schema: schemaIn, encoding: encoding, foundIn: "")
            )
            XCTAssertEqual(info.repetition, repetition, file: file, line: line)
            XCTAssertEqual(info.contentTypeSource, source, file: file, line: line)
            XCTAssertEqual(actualSchemaOut, schemaOut, file: file, line: line)
        }
        try _test(schemaIn: .object, source: .infer(.complex), repetition: .single, schemaOut: .object)
        try _test(schemaIn: .array(items: .object), source: .infer(.complex), repetition: .array, schemaOut: .object)
        try _test(
            schemaIn: .string,
            source: .infer(.primitive),
            repetition: .single,
            schemaOut: .string(contentEncoding: .binary)
        )
        try _test(
            schemaIn: .integer,
            source: .infer(.primitive),
            repetition: .single,
            schemaOut: .string(contentEncoding: .binary)
        )
        try _test(
            schemaIn: .boolean,
            source: .infer(.primitive),
            repetition: .single,
            schemaOut: .string(contentEncoding: .binary)
        )
        try _test(
            schemaIn: .string(allowedValues: ["foo"]),
            source: .infer(.primitive),
            repetition: .single,
            schemaOut: .string(contentEncoding: .binary)
        )
        try _test(
            schemaIn: .array(items: .string),
            source: .infer(.primitive),
            repetition: .array,
            schemaOut: .string(contentEncoding: .binary)
        )
        try _test(
            schemaIn: .any(of: .string, .string(allowedValues: ["foo"])),
            source: .infer(.primitive),
            repetition: .single,
            schemaOut: .string(contentEncoding: .binary)
        )
    }

    func testSchemaNamesSharedWithMultipart() throws {
        /// Checks whether `Shared`, always used as a multipart request body, is detected as also used elsewhere.
        func _test(
            multipart: String = "{ schema: { $ref: '#/components/schemas/Shared' } }",
            json: String = "{}",
            schemas: String = "Other: { type: string }",
            isShared: Bool,
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            let document = try YAMLDecoder()
                .decode(
                    OpenAPI.Document.self,
                    from: """
                        openapi: 3.1.0
                        info: { title: Test, version: 1.0.0 }
                        paths:
                          /multipart:
                            post:
                              requestBody:
                                required: true
                                content:
                                  multipart/form-data: { schema: { $ref: '#/components/schemas/Shared' } }
                              responses: { default: { description: Response } }
                          /other:
                            post:
                              requestBody:
                                required: true
                                content:
                                  multipart/form-data: \(multipart)
                              responses:
                                default:
                                  description: Response
                                  content:
                                    application/json: \(json)
                        components:
                          schemas:
                            Shared: { type: object, properties: { name: { type: string } } }
                            \(schemas)
                        """
                )
            let translator = makeTypesTranslator(components: document.components)
            let names = try translator.parseSchemaNamesSharedWithMultipart(paths: document.paths)
            XCTAssertEqual(names, isShared ? ["Shared"] : [], file: file, line: line)
        }
        let sharedRef = "{ $ref: '#/components/schemas/Shared' }"
        let otherRef = "{ $ref: '#/components/schemas/Other' }"

        // Only used as a multipart body.
        try _test(isShared: false)
        // Used directly, in an array, and nested in an inline schema.
        try _test(json: "{ schema: \(sharedRef) }", isShared: true)
        try _test(json: "{ schema: { type: array, items: \(sharedRef) } }", isShared: true)
        try _test(json: "{ schema: { type: object, properties: { nested: \(sharedRef) } } }", isShared: true)
        try _test(json: "{ schema: { type: object, additionalProperties: \(sharedRef) } }", isShared: true)
        // Used through another component schema.
        try _test(json: "{ schema: \(otherRef) }", schemas: "Other: \(sharedRef)", isShared: true)
        // Used by a component schema that isn't used by any operation, but is still generated.
        try _test(schemas: "Other: { allOf: [\(sharedRef)] }", isShared: true)
        // An unused typealias compiles without the schema being Codable.
        try _test(schemas: "Other: \(sharedRef)", isShared: false)
        try _test(schemas: "Other: { type: array, items: \(sharedRef) }", isShared: false)
        // Used as the JSON body of a part, but not when the part is raw bytes.
        let partSchema = "schema: { type: object, properties: { part: \(sharedRef) } }"
        try _test(multipart: "{ \(partSchema) }", isShared: true)
        try _test(
            multipart: "{ \(partSchema), encoding: { part: { contentType: application/octet-stream } } }",
            isShared: false
        )
    }
}
