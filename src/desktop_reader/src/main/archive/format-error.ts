/** A file that isn't the kind of archive it should be, or is damaged. The message is plain English. */
export class FormatError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'FormatError';
  }
}
