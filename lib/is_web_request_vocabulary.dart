/// A web request as a tool or the model proposes it, as the airlock grants
/// it with the redirects it may follow, and the site's response, with the
/// [CarriesOutWebRequests] driver interface that carries one out and their
/// JSON.
library;

import 'src/carries_out_web_requests.dart';

export 'src/built_bodies.dart';
export 'src/carries_out_web_requests.dart';
export 'src/creation_reading.dart';
export 'src/json_fields_to_keep.dart'
    show
        JsonFieldName,
        JsonFieldsToKeep,
        JsonIndex,
        JsonKey,
        JsonPath,
        JsonPathStep,
        KeptJsonValue,
        KeptScalar;
export 'src/tool_web_requests.dart';
export 'src/web.dart';
export 'src/wire.dart'
    hide decodePathOrFilledTemplate, decodeToolProposedRequest;
export 'src/text_windows_and_saved_files.dart';
