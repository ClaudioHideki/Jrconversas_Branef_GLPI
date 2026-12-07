/* global axios */
import ApiClient from './ApiClient';

class TelephonyReportsAPI extends ApiClient {
  constructor() {
    super('telephony_reports', { accountScoped: true });
  }

  configuration() {
    return axios.get(`${this.url}/configuration`);
  }

  result(id, params) {
    return axios.get(`${this.url}/${id}`, { params });
  }

  export(id, params, fileType) {
    return axios.get(`${this.url}/${id}/export`, {
      params: { ...params, file_type: fileType },
      responseType: 'blob',
    });
  }
}

export default new TelephonyReportsAPI();
