// GET /download/store | /download/mac (old /download/win-x64 | win-arm64 | win-msi go to the Store)
import { serve } from "../download.js";

export function onRequestGet({ params }) {
  return serve(params.os);
}
