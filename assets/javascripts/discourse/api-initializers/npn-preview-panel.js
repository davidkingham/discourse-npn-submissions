import { apiInitializer } from "discourse/lib/api";
import NpnPreviewPanel from "../components/npn-preview-panel";

export default apiInitializer((api) => {
  api.renderAfterWrapperOutlet("post-article", NpnPreviewPanel);
});
