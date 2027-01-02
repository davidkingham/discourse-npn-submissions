import Controller from "@ember/controller";

export default class SubmitController extends Controller {
  queryParams = ["type", "edit", "form", "draft", "lightroom"];
  edit = null;
  form = null;
  draft = null;
  lightroom = null;
}
