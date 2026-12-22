import { apiInitializer } from "discourse/lib/api";
import NpnGuestLine from "../components/npn-guest-line";

export default apiInitializer((api) => {
  api.renderAfterWrapperOutlet("post-article", NpnGuestLine);
});
