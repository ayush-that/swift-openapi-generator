# Streaming and structured concurrency

Learn when an HTTP request outlives the generated method that started it, and how to limit its lifetime.

## Overview

In structured concurrency, a function releases the execution resources it acquired before it returns. Generated methods that stream an HTTP body don't follow this principle. A client method that returns a streaming response body can return while the request is still in progress, and the request stays alive until you finish with the body.

### Identify the affected operations

A client method returns, or throws, a body that might still be streaming in the following cases:

- The response has a documented content type other than JSON, such as plain text, raw bytes, multipart, or an event stream. The body is an [`HTTPBody`](https://swiftpackageindex.com/apple/swift-openapi-runtime/documentation/openapiruntime/httpbody) or a [`MultipartBody`](https://swiftpackageindex.com/apple/swift-openapi-runtime/documentation/openapiruntime/multipartbody).
- The response has an undocumented status code. The payload of the `undocumented` case contains an `HTTPBody`, even if all the documented responses use JSON.
- The method throws a [`ClientError`](https://swiftpackageindex.com/apple/swift-openapi-runtime/documentation/openapiruntime/clienterror) after receiving a response, for example because of an unexpected content type. The `responseBody` property of the error contains the body.

For documented JSON responses, the method reads and decodes the whole response body before returning.

### Consume the body in the scope that made the call

Iterate the body in the same function that calls the generated method, and pass the values to a closure, instead of returning or storing the body:

```swift
func processEvents(
    from client: some APIProtocol,
    onEvent: (Components.Schemas.MyEvent) async throws -> Void
) async throws {
    let response = try await client.getEvents()
    let events = try response.ok.body.applicationJsonl
        .asDecodedJSONLines(of: Components.Schemas.MyEvent.self)
    for try await event in events {
        try await onEvent(event)
    }
    try Task.checkCancellation()
}
```

The body doesn't escape the function, so your code doesn't keep it alive after the function returns or throws. The final cancellation check is there because, depending on the transport, the sequence can end without throwing an error when the task is cancelled.

If the body is small, collect it into memory instead, for example using `String(collecting: body, upTo: 1024 * 1024)`.

> Note: This pattern limits how long you use the request, but it doesn't wait for the transport to clean up. If you stop before the end of the body, the connection can still be open for a short time after the function returns.

### Understand what happens to an unfinished body

The runtime library only forwards the sequence of bytes provided by the transport. It doesn't define when an unfinished request is cancelled, or how iteration responds to task cancellation, so check the documentation of your transport.

For example, the [AsyncHTTPClient transport](https://github.com/swift-server/swift-openapi-async-http-client) behaves as follows with HTTP/1.1:

| Action                                                      | Result                                                                                            |
| ------                                                      | ------                                                                                            |
| Read the body to the end                                    | Another request can reuse the connection.                                                         |
| Keep the body without iterating it                          | The request and its connection stay open.                                                         |
| Discard the body without iterating it                       | The request is cancelled and the connection is closed.                                            |
| Exit the loop early                                         | The request is cancelled and the connection is closed. You can't read the rest of the body later. |
| Cancel the task that iterates the body                      | The loop throws a `CancellationError` and the connection is closed.                               |
| Cancel the task that made the call, after the call returned | No effect, unless that task also iterates the body.                                               |

Bodies that you keep without reading them count towards the limit of concurrent connections to the same host, so they can cause later requests to time out. The `timeout` in the transport's configuration doesn't help, because it only applies until the response head arrives. The read timeout of the underlying `HTTPClient`, if configured, still applies.

On platforms where the [URLSession transport](https://github.com/apple/swift-openapi-urlsession) doesn't support streaming, such as Linux, it buffers the whole response before the generated method returns. No request outlives the call, but a call that returns an event stream doesn't return until the stream ends.

### Account for streamed request bodies and server responses

Streamed bodies that you provide can also outlive the method you pass them to or return them from:

- On the client, the transport can still be reading a streamed request body after the generated method returns, even if the response is JSON. The AsyncHTTPClient transport reads it in a separate task, which isn't cancelled together with the task that made the call. Make sure that the sequence you provide always finishes.
- On the server, the transport reads a streamed response body after your handler returns. Don't tie resources that the body needs to the scope of the handler, for example using `defer`. Release them when the sequence ends, for example in the `onTermination` closure of an `AsyncStream` continuation.
